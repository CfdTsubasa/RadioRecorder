import Foundation

// Represents one parallel download chunk for timefree recording.
struct RecordingChunk {
    let playlistURLs: [String]
    let outputPath: String   // temp file for multi-chunk; final file for single-chunk
    let totalSeconds: Int
}

@MainActor
class RecorderService: ObservableObject {
    static let shared = RecorderService()

    // Map jobId → all ffmpeg Processes (one per chunk)
    private var processes: [UUID: [Process]] = [:]

    // MARK: - Timefree Recording (supports parallel chunks)

    func recordTimefree(
        job: RecordingJob,
        chunks: [RecordingChunk],
        authToken: String,
        cookie: String? = nil,
        onProgress: @escaping @MainActor (Double, Int, Double) -> Void,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        guard !chunks.isEmpty else {
            completion(.failure(RadikoError.networkError("No chunks provided")))
            return
        }

        Task.detached { [weak self] in
            guard let self else { return }

            let totalSecs = chunks.reduce(0) { $0 + $1.totalSeconds }

            // Thread-safe aggregated progress state
            let state = ChunkProgressState(count: chunks.count, totalSecs: totalSecs)

            let perChunkProgress: (Int) -> @Sendable (Int, Double) -> Void = { idx in
                return { elapsed, speed in
                    let (progress, sumElapsed, avgSpeed) = state.update(idx: idx, elapsed: elapsed, speed: speed)
                    Task { @MainActor in onProgress(progress, sumElapsed, avgSpeed) }
                }
            }

            // Run all chunks in parallel
            let headers = self.ffmpegHeaders(authToken: authToken, cookie: cookie, referer: "https://radiko.jp/")
            var firstError: Error?
            await withTaskGroup(of: (Int, Result<Void, Error>).self) { group in
                for (i, chunk) in chunks.enumerated() {
                    let chunkOnProgress = perChunkProgress(i)
                    group.addTask {
                        let chunkKey = UUID()
                        for urlStr in chunk.playlistURLs {
                            let result = await self.runFFmpeg(
                                args: [
                                    "-y", "-loglevel", "warning",
                                    "-progress", "pipe:2", "-nostats",
                                    "-seekable", "0",
                                    "-http_seekable", "0",
                                    "-icy", "0",
                                    "-headers", headers,
                                    "-i", urlStr,
                                    "-acodec", "copy",
                                    chunk.outputPath,
                                ],
                                chunkKey: chunkKey,
                                jobId: job.id,
                                totalSeconds: chunk.totalSeconds,
                                onProgress: chunkOnProgress
                            )
                            if case .success = result { return (i, .success(())) }
                        }
                        return (i, .failure(RadikoError.networkError("chunk \(i): all hosts failed")))
                    }
                }
                for await (_, result) in group {
                    if case .failure(let e) = result, firstError == nil { firstError = e }
                }
            }

            if let err = firstError {
                await MainActor.run { completion(.failure(err)) }
                return
            }

            // If multiple chunks, concatenate into final output
            if chunks.count > 1 {
                let concatResult = await self.concatenate(
                    tempPaths: chunks.map(\.outputPath),
                    finalPath: job.outputPath
                )
                // Clean up temp files
                for c in chunks {
                    try? FileManager.default.removeItem(atPath: c.outputPath)
                }
                if case .failure(let e) = concatResult {
                    await MainActor.run { completion(.failure(e)) }
                    return
                }
            }

            await MainActor.run {
                onProgress(1.0, totalSecs, 0)
                completion(.success(()))
            }
        }
    }

    // MARK: - Live Recording

    func recordLive(
        job: RecordingJob,
        streamURL: String,
        durationSec: Int,
        authToken: String,
        cookie: String? = nil,
        onProgress: @escaping @MainActor (Double, Int, Double) -> Void,
        completion: @escaping @MainActor (Result<Void, Error>) -> Void
    ) {
        let headers = ffmpegHeaders(authToken: authToken, cookie: cookie)

        Task.detached { [weak self] in
            guard let self else { return }
            let key = UUID()
            let result = await self.runFFmpeg(
                args: [
                    "-y", "-loglevel", "warning",
                    "-progress", "pipe:2", "-nostats",
                    "-headers", headers,
                    "-i", streamURL,
                    "-t", String(durationSec),
                    "-acodec", "copy",
                    job.outputPath,
                ],
                chunkKey: key,
                jobId: job.id,
                totalSeconds: durationSec,
                onProgress: { elapsed, speed in
                    let progress = durationSec > 0 ? min(Double(elapsed) / Double(durationSec), 1.0) : 0.0
                    Task { @MainActor in onProgress(progress, elapsed, speed) }
                }
            )
            await MainActor.run {
                switch result {
                case .success:
                    onProgress(1.0, durationSec, 0)
                    completion(.success(()))
                case .failure(let e):
                    completion(.failure(e))
                }
            }
        }
    }

    // MARK: - Cancel

    func cancel(jobId: UUID) {
        processes[jobId]?.forEach { $0.terminate() }
        processes.removeValue(forKey: jobId)
    }

    // MARK: - Internal: run ffmpeg with progress capture

    private func runFFmpeg(
        args: [String],
        chunkKey: UUID,
        jobId: UUID,
        totalSeconds: Int,
        onProgress: @escaping @Sendable (Int, Double) -> Void
    ) async -> Result<Void, Error> {
        let p = Process()
        p.executableURL = ffmpegURL()
        p.arguments = args

        if let outPath = args.last {
            let dir = URL(fileURLWithPath: outPath).deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        }

        // Capture stderr for -progress output
        let stderrPipe = Pipe()
        p.standardError = stderrPipe

        await MainActor.run {
            self.processes[jobId, default: []].append(p)
        }

        // Parse stderr on its delivery queue
        let parser = ProgressParser(totalSeconds: totalSeconds, onProgress: onProgress)
        stderrPipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            guard !data.isEmpty else {
                handle.readabilityHandler = nil
                return
            }
            if let text = String(data: data, encoding: .utf8) {
                parser.feed(text)
            }
        }

        return await withCheckedContinuation { cont in
            p.terminationHandler = { proc in
                stderrPipe.fileHandleForReading.readabilityHandler = nil
                if proc.terminationStatus == 0 {
                    cont.resume(returning: .success(()))
                } else {
                    cont.resume(returning: .failure(
                        RadikoError.networkError("ffmpeg exited \(proc.terminationStatus)")
                    ))
                }
            }
            do {
                try p.run()
            } catch {
                cont.resume(returning: .failure(error))
            }
        }
    }

    // MARK: - Internal: ffmpeg concat

    private func concatenate(tempPaths: [String], finalPath: String) async -> Result<Void, Error> {
        let listFile = NSTemporaryDirectory() + "concat_\(UUID().uuidString).txt"
        let content = tempPaths.map { "file '\($0)'" }.joined(separator: "\n")
        do {
            try content.write(toFile: listFile, atomically: true, encoding: .utf8)
        } catch {
            return .failure(error)
        }

        let p = Process()
        p.executableURL = ffmpegURL()
        p.arguments = [
            "-y", "-loglevel", "warning",
            "-f", "concat", "-safe", "0",
            "-i", listFile,
            "-c", "copy",
            finalPath,
        ]

        let dir = URL(fileURLWithPath: finalPath).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        return await withCheckedContinuation { cont in
            p.terminationHandler = { proc in
                try? FileManager.default.removeItem(atPath: listFile)
                if proc.terminationStatus == 0 {
                    cont.resume(returning: .success(()))
                } else {
                    cont.resume(returning: .failure(
                        RadikoError.networkError("ffmpeg concat exited \(proc.terminationStatus)")
                    ))
                }
            }
            do { try p.run() } catch { cont.resume(returning: .failure(error)) }
        }
    }

    // MARK: - Helpers

    nonisolated private func ffmpegHeaders(authToken: String, cookie: String? = nil, referer: String? = nil) -> String {
        var lines = [
            "X-Radiko-AuthToken: \(authToken)",
            "X-Radiko-App: pc_html5",
            "X-Radiko-App-Version: 0.0.1",
            "X-Radiko-User: dummy_user",
            "X-Radiko-Device: pc",
        ]
        if let c = cookie { lines.append("Cookie: \(c)") }
        if let r = referer { lines += ["Referer: \(r)", "Origin: https://radiko.jp"] }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    private func ffmpegURL() -> URL {
        let candidates = ["/usr/local/bin/ffmpeg", "/opt/homebrew/bin/ffmpeg", "/usr/bin/ffmpeg"]
        return candidates
            .first(where: { FileManager.default.fileExists(atPath: $0) })
            .map(URL.init(fileURLWithPath:))
            ?? URL(fileURLWithPath: "/usr/local/bin/ffmpeg")
    }
}

// MARK: - Thread-safe aggregate progress state for parallel chunks

private final class ChunkProgressState: @unchecked Sendable {
    private let lock = NSLock()
    private var elapsed: [Int]
    private var speed: [Double]
    private let totalSecs: Int

    init(count: Int, totalSecs: Int) {
        self.elapsed  = [Int](repeating: 0, count: count)
        self.speed    = [Double](repeating: 0, count: count)
        self.totalSecs = totalSecs
    }

    /// Returns (progress 0–1, sumElapsed, avgSpeed)
    func update(idx: Int, elapsed: Int, speed: Double) -> (Double, Int, Double) {
        lock.lock()
        defer { lock.unlock() }
        self.elapsed[idx] = elapsed
        self.speed[idx]   = speed
        let sumElapsed = self.elapsed.reduce(0, +)
        let nonZeroSpeeds = self.speed.filter { $0 > 0 }
        let avgSpeed = nonZeroSpeeds.isEmpty ? 0.0 : nonZeroSpeeds.reduce(0, +) / Double(nonZeroSpeeds.count)
        let progress = totalSecs > 0 ? min(Double(sumElapsed) / Double(totalSecs), 1.0) : 0.0
        return (progress, sumElapsed, avgSpeed)
    }
}

// MARK: - Progress parser (called from readabilityHandler serial queue)

private final class ProgressParser: @unchecked Sendable {
    private var buffer = ""
    private let totalSeconds: Int
    private let onProgress: @Sendable (Int, Double) -> Void

    init(totalSeconds: Int, onProgress: @escaping @Sendable (Int, Double) -> Void) {
        self.totalSeconds = totalSeconds
        self.onProgress = onProgress
    }

    func feed(_ text: String) {
        buffer += text
        var lines = buffer.components(separatedBy: "\n")
        buffer = lines.removeLast()   // keep the incomplete last line

        var elapsedSecs: Int?
        var speedX: Double?

        for line in lines {
            if line.hasPrefix("out_time=") {
                let t = String(line.dropFirst("out_time=".count))
                elapsedSecs = parseHMS(t)
            } else if line.hasPrefix("speed=") {
                let s = line.dropFirst("speed=".count)
                    .trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "x", with: "")
                speedX = Double(s)
            }
        }

        if let elapsed = elapsedSecs {
            onProgress(elapsed, speedX ?? 0.0)
        }
    }

    private func parseHMS(_ s: String) -> Int {
        // "HH:MM:SS.ffffff" or "N/A"
        let parts = s.components(separatedBy: ":").prefix(3)
        let arr = Array(parts)
        guard arr.count == 3,
              let h = Int(arr[0]),
              let m = Int(arr[1]),
              let sec = Double(arr[2])
        else { return 0 }
        return h * 3600 + m * 60 + Int(sec)
    }
}

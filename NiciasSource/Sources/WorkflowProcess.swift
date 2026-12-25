import Foundation
import Darwin

/// One invocation. Serialize launch, pipe reads, cancellation and exit on the same queue.
/// A stopped process cannot resume its caller until Foundation has reaped it.
final class WorkflowProcess: @unchecked Sendable {
    /// Spotlight only needs a prefix of the output. Reap the producer once enough
    /// complete lines have arrived, retaining original whitespace in file names.
    private struct LineLimitReached: Error {}
    private var remainingLines: Int?

    private init(maxOutputLines: Int?) {
        remainingLines = maxOutputLines
    }

    private let queue = DispatchQueue(label: "Nicias.WorkflowProcess", qos: .userInitiated)
    private let process = Process()
    private var continuation: CheckedContinuation<Output, Error>?
    private var readers: [DispatchSourceRead] = []
    private var output = [Data(), Data()]
    private var exitStatus: Int32?
    private var groupID: pid_t?
    private var stopReason: Error?
    private var stopping = false
    private var deadline: DispatchWorkItem?

    static func run(executable: URL, arguments: [String], environment: [String: String],
                    currentDirectory: URL, timeout: TimeInterval, maxOutputLines: Int? = nil) async throws -> String {
        if let maxOutputLines, maxOutputLines <= 0 { return "" }
        let result = try await capture(executable: executable, arguments: arguments, environment: environment,
                                       currentDirectory: currentDirectory, timeout: timeout, maxOutputLines: maxOutputLines)
        guard result.exitCode == 0 else {
            throw AppError("脚本执行失败（退出码 \(result.exitCode)）：\(snippet(result.stderr, limit: 180))")
        }
        return maxOutputLines == nil ? result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : result.stdout
    }

    struct Output: Sendable {
        let exitCode: Int32
        let stdout: String
        let stderr: String
    }

    /// System tools have their own exit semantics (for example, Escape during selection).
    static func capture(executable: URL, arguments: [String],
                        environment: [String: String] = ProcessInfo.processInfo.environment,
                        currentDirectory: URL = FileManager.default.temporaryDirectory,
                        timeout: TimeInterval? = nil, maxOutputLines: Int? = nil) async throws -> Output {
        let invocation = WorkflowProcess(maxOutputLines: maxOutputLines)
        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            let result: Output = try await withCheckedThrowingContinuation { continuation in
                invocation.queue.async {
                    invocation.start(executable, arguments, environment, currentDirectory, timeout, continuation)
                }
            }
            try Task.checkCancellation()
            return result
        } onCancel: {
            invocation.queue.async { invocation.stop(CancellationError()) }
        }
    }

    private func start(_ executable: URL, _ arguments: [String], _ environment: [String: String],
                       _ directory: URL, _ timeout: TimeInterval?, _ reply: CheckedContinuation<Output, Error>) {
        if let stopReason { reply.resume(throwing: stopReason); return }
        continuation = reply
        process.executableURL = executable
        process.arguments = arguments
        process.environment = environment
        process.currentDirectoryURL = directory
        let pipes = [Pipe(), Pipe()]
        process.standardOutput = pipes[0]
        process.standardError = pipes[1]
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { task in
            self.queue.async {
                self.exitStatus = task.terminationStatus
                self.finishIfReady()
            }
        }
        do {
            try process.run()
        } catch {
            finish(.failure(AppError("无法启动 \(executable.lastPathComponent)：\(error.localizedDescription)")))
            return
        }
        // Signal only a dedicated group led by this child, never the app's own group.
        let pid = process.processIdentifier
        if pid > 1 && getpgid(pid) == pid { groupID = pid }
        for (index, pipe) in pipes.enumerated() {
            let handle = pipe.fileHandleForReading
            // A stale readability event must never block cancellation on this queue.
            let fd = handle.fileDescriptor
            guard fcntl(fd, F_SETFL, fcntl(fd, F_GETFL) | O_NONBLOCK) != -1 else {
                stop(AppError("无法设置脚本输出管道"))
                return
            }
            let reader = DispatchSource.makeReadSource(fileDescriptor: handle.fileDescriptor, queue: queue)
            readers.append(reader)
            reader.setEventHandler { [weak self] in self?.read(handle, at: index) }
            reader.setCancelHandler { try? handle.close() }
            reader.resume()
        }
        guard let timeout else { return }
        let timer = DispatchWorkItem { [weak self] in self?.stop(AppError("脚本执行超时")) }
        deadline = timer
        queue.asyncAfter(deadline: .now() + timeout, execute: timer)
    }

    private func read(_ handle: FileHandle, at index: Int) {
        guard continuation != nil, !readers[index].isCancelled else { return }
        var bytes = [UInt8](repeating: 0, count: 32_768)
        let count = Darwin.read(handle.fileDescriptor, &bytes, bytes.count)
        if count > 0 {
            guard stopReason == nil else { return }
            if index == 0, var lines = remainingLines {
                for i in 0..<count where bytes[i] == 0x0A {
                    lines -= 1
                    if lines == 0 {
                        output[0].append(contentsOf: bytes.prefix(i))
                        stop(LineLimitReached())
                        return
                    }
                }
                remainingLines = lines
            }
            output[index].append(contentsOf: bytes.prefix(count))
        } else if count == 0 {
            readers[index].cancel()
            finishIfReady()
        } else if errno != EINTR && errno != EAGAIN {
            readers[index].cancel()
            stop(AppError("无法读取脚本输出"))
        }
    }

    private func stop(_ reason: Error) {
        guard stopReason == nil else { return }
        stopReason = reason
        guard continuation != nil else { return } // Cancellation can beat launch.
        stopping = true
        signal(SIGTERM)
        awaitShutdown(until: .now() + .milliseconds(250), escalated: false)
    }

    // SIGKILL delivery and child reaping are asynchronous. Wait for the group to disappear
    // before releasing temporary input files, with a bounded grace period for descendants.
    private func awaitShutdown(until limit: DispatchTime, escalated: Bool) {
        let alive = groupID.map { killpg($0, 0) == 0 || errno != ESRCH } ?? process.isRunning
        if alive && DispatchTime.now() < limit {
            queue.asyncAfter(deadline: .now() + .milliseconds(10)) {
                self.awaitShutdown(until: limit, escalated: escalated)
            }
        } else if alive && !escalated {
            signal(SIGKILL)
            awaitShutdown(until: .now() + .milliseconds(500), escalated: true)
        } else {
            stopping = false
            finishIfReady()
        }
    }

    private func signal(_ number: Int32) {
        if let groupID {
            _ = killpg(groupID, number)
        } else if process.isRunning {
            _ = kill(process.processIdentifier, number)
        }
    }

    private func finishIfReady() {
        guard continuation != nil, let exitStatus, !stopping else { return }
        if stopReason is LineLimitReached {
            finish(.success(Output(exitCode: 0, stdout: String(decoding: output[0], as: UTF8.self), stderr: "")))
            return
        }
        if let stopReason {
            finish(.failure(stopReason))
            return
        }
        // Drain both pipes even if the process exited before the last read event.
        guard readers.allSatisfy({ $0.isCancelled }) else { return }
        finish(.success(Output(exitCode: exitStatus, stdout: String(decoding: output[0], as: UTF8.self),
                               stderr: String(decoding: output[1], as: UTF8.self))))
    }

    private func finish(_ result: Result<Output, Error>) {
        deadline?.cancel()
        process.terminationHandler = nil
        for reader in readers { reader.cancel() }
        let reply = continuation
        continuation = nil
        reply?.resume(with: result)
    }
}

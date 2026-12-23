import Foundation
import Darwin
import IOKit

// MARK: - Darwin Unified Memory Reader (host_statistics64)

public enum UnifiedMemoryReader {
    public static func sample(
        ollamaBytes: UInt64 = 0,
        pressure: MemoryPressureLevel = .normal
    ) -> UnifiedMemorySnapshot {
        let totalBytes = ProcessInfo.processInfo.physicalMemory
        let hostPort = mach_host_self()
        defer { mach_port_deallocate(mach_task_self_, hostPort) }

        var pageSize: vm_size_t = 0
        host_page_size(hostPort, &pageSize)
        let pageBytes = UInt64(pageSize > 0 ? pageSize : 16384)

        var vmStats = vm_statistics64_data_t()
        var count = mach_msg_type_number_t(
            MemoryLayout<vm_statistics64_data_t>.stride / MemoryLayout<integer_t>.stride
        )

        let kr: kern_return_t = withUnsafeMutablePointer(to: &vmStats) { statsPtr in
            statsPtr.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { intPtr in
                host_statistics64(hostPort, HOST_VM_INFO64, intPtr, &count)
            }
        }

        guard kr == KERN_SUCCESS else {
            return UnifiedMemorySnapshot(
                totalBytes: totalBytes,
                appBytes: 0,
                wiredBytes: 0,
                compressedBytes: 0,
                cachedFilesBytes: 0,
                freeBytes: totalBytes,
                ollamaBytes: ollamaBytes,
                pressure: pressure,
                timestamp: Date()
            )
        }

        let internalPages = UInt64(vmStats.internal_page_count)
        let purgeablePages = UInt64(vmStats.purgeable_count)
        let appPages = internalPages > purgeablePages ? (internalPages - purgeablePages) : 0

        let appBytes = appPages * pageBytes
        let wiredBytes = UInt64(vmStats.wire_count) * pageBytes
        let compressedBytes = UInt64(vmStats.compressor_page_count) * pageBytes
        let cachedFilesBytes = (UInt64(vmStats.external_page_count) + purgeablePages) * pageBytes
        let freeBytes = (UInt64(vmStats.free_count) + UInt64(vmStats.speculative_count)) * pageBytes

        return UnifiedMemorySnapshot(
            totalBytes: totalBytes,
            appBytes: appBytes,
            wiredBytes: wiredBytes,
            compressedBytes: compressedBytes,
            cachedFilesBytes: cachedFilesBytes,
            freeBytes: freeBytes,
            ollamaBytes: ollamaBytes,
            pressure: pressure,
            timestamp: Date()
        )
    }
}

// MARK: - Event-Driven Memory Pressure Monitor (DispatchSourceMemoryPressure)

public final class MemoryPressureMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.qitower.memory.pressure", qos: .utility)
    private var source: DispatchSourceMemoryPressure?
    private let lock = NSLock()
    private var _currentLevel: MemoryPressureLevel = .normal

    public var currentLevel: MemoryPressureLevel {
        lock.lock()
        defer { lock.unlock() }
        return _currentLevel
    }

    public init() {}

    deinit {
        stop()
    }

    public func start(onChange: @escaping @Sendable (MemoryPressureLevel) -> Void) {
        lock.lock()
        defer { lock.unlock() }
        guard source == nil else { return }

        let pressureSource = DispatchSource.makeMemoryPressureSource(
            eventMask: [.normal, .warning, .critical],
            queue: queue
        )
        pressureSource.setEventHandler { [weak self] in
            guard let self else { return }
            let event = pressureSource.data
            let level: MemoryPressureLevel
            if event.contains(.critical) {
                level = .critical
            } else if event.contains(.warning) {
                level = .warning
            } else {
                level = .normal
            }
            self.lock.lock()
            let previous = self._currentLevel
            self._currentLevel = level
            self.lock.unlock()

            if level != previous {
                onChange(level)
            }
        }
        self.source = pressureSource
        pressureSource.resume()
    }

    public func stop() {
        lock.lock()
        let active = source
        source = nil
        lock.unlock()
        active?.cancel()
    }
}

// MARK: - IOKit HIDIdleTime Away Detection

public enum HIDIdleDetector {
    /// Reads macOS IOHIDSystem `HIDIdleTime` in seconds (zero polling overhead, direct kernel registry lookup).
    public static func idleSeconds() -> TimeInterval? {
        let matching = IOServiceMatching("IOHIDSystem")
        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != 0 else { return nil }
        defer { IOObjectRelease(service) }

        guard let cfProp = IORegistryEntryCreateCFProperty(
            service,
            "HIDIdleTime" as CFString,
            kCFAllocatorDefault,
            0
        )?.takeRetainedValue() else {
            return nil
        }

        if let number = cfProp as? NSNumber {
            let nanos = number.uint64Value
            return TimeInterval(nanos) / 1_000_000_000.0
        }

        if let data = cfProp as? Data, data.count >= MemoryLayout<UInt64>.size {
            let nanos = data.withUnsafeBytes { ptr in
                ptr.load(as: UInt64.self)
            }
            return TimeInterval(nanos) / 1_000_000_000.0
        }

        return nil
    }
}

// MARK: - Ollama Local API (/api/ps & keep_alive: 0 Weight Unload)

public final class OllamaClient: @unchecked Sendable {
    private let baseURL: URL
    private let session: URLSession

    public init(port: UInt16 = LocalServiceKind.ollama.defaultPort) {
        self.baseURL = URL(string: "http://127.0.0.1:\(port)")!
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 2.0
        config.timeoutIntervalForResource = 5.0
        config.waitsForConnectivity = false
        self.session = URLSession(configuration: config)
    }

    private struct PSResponse: Decodable {
        struct ModelDetails: Decodable {
            let parameter_size: String?
            let quantization_level: String?
        }
        struct Entry: Decodable {
            let name: String
            let model: String?
            let size: UInt64?
            let size_vram: UInt64?
            let expires_at: String?
            let details: ModelDetails?
        }
        let models: [Entry]?
    }

    /// Queries `GET /api/ps` for currently resident models in Unified Memory.
    public func fetchRunningModels() async -> [OllamaModelInfo] {
        let url = baseURL.appendingPathComponent("api/ps")
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.timeoutInterval = 1.8

        do {
            let (data, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
                return []
            }
            let decoded = try JSONDecoder().decode(PSResponse.self, from: data)
            return (decoded.models ?? []).map { entry in
                OllamaModelInfo(
                    name: entry.name,
                    model: entry.model ?? entry.name,
                    sizeBytes: entry.size ?? 0,
                    sizeVRAMBytes: entry.size_vram ?? 0,
                    parameterSize: entry.details?.parameter_size ?? "",
                    quantizationLevel: entry.details?.quantization_level ?? "",
                    expiresAt: entry.expires_at
                )
            }
        } catch {
            return []
        }
    }

    /// Gracefully unloads a loaded model from Unified Memory using `keep_alive: 0`.
    @discardableResult
    public func unloadModel(name: String) async -> Bool {
        let url = baseURL.appendingPathComponent("api/generate")
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 5.0
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")

        let body: [String: Any] = [
            "model": name,
            "keep_alive": 0
        ]
        guard let jsonData = try? JSONSerialization.data(withJSONObject: body) else {
            return false
        }
        req.httpBody = jsonData

        do {
            let (_, response) = try await session.data(for: req)
            guard let http = response as? HTTPURLResponse else { return false }
            return (200...299).contains(http.statusCode)
        } catch {
            return false
        }
    }

    /// Unloads all currently resident Ollama models sequentially and returns count unloaded.
    public func unloadAllModels() async -> Int {
        let models = await fetchRunningModels()
        var unloaded = 0
        for model in models {
            if await unloadModel(name: model.name) {
                unloaded += 1
            }
        }
        return unloaded
    }
}

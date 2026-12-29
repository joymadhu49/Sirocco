import AppKit

/// How busy each processor core was since the last time it was asked.
struct ProcessorLoad {
    private var previous: [(busy: UInt64, total: UInt64)] = []

    mutating func sample() -> [Double] {
        var count: natural_t = 0
        var info: processor_info_array_t?
        var size: mach_msg_type_number_t = 0
        guard host_processor_info(mach_host_self(), PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) == KERN_SUCCESS,
              let info else { return [] }
        defer { vm_deallocate(mach_task_self_, vm_address_t(bitPattern: info), vm_size_t(size) * vm_size_t(MemoryLayout<integer_t>.stride)) }

        let ticks = (0 ..< Int(count)).map { core -> (busy: UInt64, total: UInt64) in
            let base = core * Int(CPU_STATE_MAX)
            func value(_ state: Int32) -> UInt64 { UInt64(UInt32(bitPattern: info[base + Int(state)])) }
            let busy = value(CPU_STATE_USER) + value(CPU_STATE_SYSTEM) + value(CPU_STATE_NICE)
            return (busy, busy + value(CPU_STATE_IDLE))
        }
        defer { previous = ticks }
        guard previous.count == ticks.count else { return [] }
        return zip(ticks, previous).map { now, then in
            // The counters are 32 bits wide and wrap.
            guard now.total > then.total, now.busy >= then.busy else { return 0 }
            return min(Double(now.busy - then.busy) / Double(now.total - then.total), 1)
        }
    }
}

/// An app and everything it runs, with its share of the processor.
struct BusyApp: Identifiable, Equatable {
    var name: String
    /// The app bundle, or the program when it is not part of one.
    var path: String
    /// In percent of one core, as Activity Monitor counts it.
    var load: Double
    var id: String { path }

    var icon: NSImage { NSWorkspace.shared.icon(forFile: path) }

    /// The busiest apps right now. Runs `ps`, which can see every process without privileges.
    static func busiest(_ limit: Int) -> [BusyApp] {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/ps")
        process.arguments = ["-Axo", "pcpu=,comm="]
        process.environment = ["LC_ALL": "C"]
        let output = Pipe()
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return [] }
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        var apps: [String: BusyApp] = [:]
        for line in String(decoding: data, as: UTF8.self).split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: true)
            guard parts.count == 2, let load = Double(parts[0]), load > 0 else { continue }
            let command = parts[1].trimmingCharacters(in: .whitespaces)
            // A helper deep inside an app counts towards the app.
            let path = command.range(of: ".app/").map { String(command[..<$0.lowerBound]) + ".app" } ?? command
            let name = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
            apps[path, default: BusyApp(name: path.hasSuffix(".app") ? name : (path as NSString).lastPathComponent, path: path, load: 0)].load += load
        }
        return Array(apps.values.sorted { $0.load > $1.load }.prefix(limit))
    }
}

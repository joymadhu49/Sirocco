// SiroccoHelper: the root daemon behind Sirocco.app.
//
// Registered by the app through SMAppService and started by launchd from inside the app
// bundle. FanController decides what the fans do; this file runs it and connects it to launchd,
// XPC and sleep. The control loop has a queue of its own and XPC never waits for it, so the
// helper answers the app even while macOS takes its time letting go of the fans.
import Foundation

func log(_ message: String) {
    let stamp = ISO8601DateFormatter().string(from: Date())
    FileHandle.standardError.write(Data("\(stamp) \(message)\n".utf8))
}

guard getuid() == 0 else {
    log("SiroccoHelper must be started by launchd as root")
    exit(1)
}
guard let smc = SMC() else {
    log("cannot open AppleSMC")
    exit(1)
}

// launchd appends stderr to the log for ever; start over once it is past 1 MB.
var logInfo = stat()
if fstat(STDERR_FILENO, &logInfo) == 0, logInfo.st_size > 1_000_000 { ftruncate(STDERR_FILENO, 0) }

// The helper lives in Sirocco.app/Contents/MacOS, so Bundle.main is the app bundle.
let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
log("SiroccoHelper \(version) started")

let control = DispatchQueue(label: "com.joymadhu.sirocco.control")
let status = StatusBox()
let controller = FanController(
    hardware: smc, config: ConfigStore.load(), version: version,
    read: { Readings(temperature: Sensors.chipTemperature(), onAC: Sensors.onACPower(), idleSeconds: Sensors.idleSeconds()) },
    now: uptime, log: log)

// MARK: Control loop

let timer = DispatchSource.makeTimerSource(queue: control)

/// Runs one step and schedules the next.
func step() {
    let delay = controller.step()
    status.store(controller.status)
    timer.schedule(deadline: .now() + delay, leeway: .milliseconds(delay < 1 ? 20 : 200))
}

/// Never leave the fans pinned on the way out. On the control queue.
func stop(_ reason: String) -> Never {
    controller.release(reason)
    exit(0)
}

timer.setEventHandler { step() }
timer.schedule(deadline: .now())
timer.resume()

// MARK: XPC

let service = HelperService(
    status: status,
    onApply: { config in
        control.async {
            do { try ConfigStore.save(controller.apply(config)) } catch {
                log("could not save config: \(error.localizedDescription)")
            }
            step()
        }
    },
    onRestart: { control.asyncAfter(deadline: .now() + 0.1) { stop("restart requested") } })

let listener = NSXPCListener(machServiceName: Identity.helperLabel)
// Only a Sirocco.app signed by our team gets a connection; the check happens before
// shouldAcceptNewConnection is ever called.
listener.setConnectionCodeSigningRequirement(Identity.appRequirement)
listener.delegate = service
listener.resume()

// MARK: Sleep, signals, updates

// macOS takes the fans back during sleep anyway. Letting go first leaves nothing half held.
let sleepWatcher = SleepWatcher(queue: control) { controller.pause(for: 5, reason: "sleep") }

let signalSources = [SIGTERM, SIGINT].map { number -> DispatchSourceSignal in
    signal(number, SIG_IGN)
    let source = DispatchSource.makeSignalSource(signal: number, queue: control)
    source.setEventHandler { stop("stopping") }
    source.resume()
    return source
}

/// An update replaces the whole app bundle, this binary included, but the old process keeps
/// running. When the file on disk is no longer the one we started from, hand the fans back
/// and exit; launchd's KeepAlive starts the new binary in its place.
func fileIdentity(_ path: String) -> [Int]? {
    var info = stat()
    guard stat(path, &info) == 0 else { return nil }
    return [Int(info.st_ino), info.st_mtimespec.tv_sec]
}
let executablePath = Bundle.main.executablePath ?? CommandLine.arguments[0]
let startedFrom = fileIdentity(executablePath)
let updateCheck = DispatchSource.makeTimerSource(queue: control)
updateCheck.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(1))
updateCheck.setEventHandler {
    let current = fileIdentity(executablePath)
    if current != startedFrom { stop(current == nil ? "app was removed" : "binary replaced by an update") }
}
updateCheck.resume()

// If the control loop ever hangs, start afresh: launchd relaunches the helper, which first
// frees any fan the old process still held.
let watchdog = DispatchSource.makeTimerSource(queue: .global())
watchdog.schedule(deadline: .now() + 10, repeating: 10, leeway: .seconds(1))
watchdog.setEventHandler {
    guard status.age > 30 else { return }
    log("control loop stopped responding, restarting")
    _exit(1)
}
watchdog.resume()

withExtendedLifetime((listener, service, sleepWatcher, signalSources, updateCheck, watchdog)) { dispatchMain() }

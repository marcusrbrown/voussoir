import AppKit
import VoussoirCore

setvbuf(stdout, nil, _IOLBF, 0)
let paths = try AppPaths().prepared()
let app = VoussoirApplication.shared
let delegate = AppDelegate(paths: paths)
app.delegate = delegate

let ran = Engine.run(paths: paths) {
    #if DEBUG
    if let origin = EngineCheck.origin(in: CommandLine.arguments) { return EngineCheck.start(origin: origin, paths: paths) }
    if let (origin, folder) = UICheck.arguments(in: CommandLine.arguments) {
        try! UICheck.prepare(paths, origin: origin)
        delegate.start(inBackground: true)
        return UICheck.run(app: delegate, model: delegate.model!, origin: origin, folder: folder)
    }
    #endif
    delegate.start()
}
exit(ran ? 0 : 1)

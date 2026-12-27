import AppKit
import CraEngine
import VoussoirCore

setvbuf(stdout, nil, _IOLBF, 0)
let paths = try AppPaths().prepared()
let app = VoussoirApplication.shared
let delegate = AppDelegate()
app.delegate = delegate

let ran = Engine.run(paths: paths) {
    if let origin = EngineCheck.origin(in: CommandLine.arguments) { EngineCheck.start(origin: origin, paths: paths) }
}
exit(ran ? 0 : 1)

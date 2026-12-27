import AppKit
import VoussoirCore

// The engine's private DevTools pipe, which presses extension buttons, can only use descriptors 3 and 4. Hold them before
// anything else opens a file; the engine takes them over.
let null = open("/dev/null", O_RDWR | O_CLOEXEC)
for descriptor in [Int32(3), 4] where descriptor != null && fcntl(descriptor, F_GETFD) == -1 {
    dup2(null, descriptor)
    _ = fcntl(descriptor, F_SETFD, FD_CLOEXEC)
}
setvbuf(stdout, nil, _IOLBF, 0)
let paths = try AppPaths().prepared()
let app = VoussoirApplication.shared
let delegate = AppDelegate(paths: paths)
app.delegate = delegate

#if DEBUG
let request = CheckRequest()
let extensions = request?.kind == .ui ? [request!.folder.appending(path: "extension")] : []
#else
let extensions: [URL] = []
#endif

let ran = Engine.run(paths: paths, extensions: extensions) {
    #if DEBUG
    switch request?.kind {
    case .engine: return EngineCheck.start(origin: request!.origin, paths: paths)
    case .ui, .blocker:
        try! UICheck.prepare(paths, origin: request!.origin)
        delegate.start(inBackground: true)
        if request?.kind == .blocker { return UICheck.runBlocker(model: delegate.model!, origin: request!.origin) }
        return UICheck.run(app: delegate, model: delegate.model!, origin: request!.origin, folder: request!.folder)
    case nil: break
    }
    #endif
    delegate.start()
}
exit(ran ? 0 : 1)

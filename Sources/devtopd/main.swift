import Engine
import Foundation
import LocalDomains

// devtopd: Devtop's local domains (reverse proxy, HTTPS, DNS). launchd runs it as this user from Devtop.app/Contents/Helpers.
setvbuf(stdout, nil, _IOLBF, 0)
if CommandLine.arguments.contains("--version") { print(Daemon.version); exit(0) }
do {
    try Daemon().run()
} catch {
    FileHandle.standardError.write(Data("devtopd couldn't start: \(error)\n".utf8))
    exit(1)
}

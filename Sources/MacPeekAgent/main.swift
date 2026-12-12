import Foundation
import AgentServiceKit

// macpeek-agent: MacPeek Remote's agent as a background service, installed with
//   curl -fsSL https://macpeekapp.com/install.sh | sudo sh
// The same agent core as MacPeek's Remote management (RemoteAgent), run by launchd at boot as the installing admin.
// Commands are parsed by AgentServiceKit (tested on Linux); what they do on the Mac is in Commands.swift.

setvbuf(stdout, nil, _IOLBF, 0)

let command: AgentCommand
do {
    command = try AgentCommand.parse(Array(CommandLine.arguments.dropFirst()))
} catch {
    FileHandle.standardError.write(Data("macpeek-agent: \(error)\n".utf8))
    exit(64)
}

switch command {
case .version:
    print("macpeek-agent \(AgentBuild.version)")
    exit(0)
case .help(let topic):
    print(AgentCommand.helpText(topic, version: AgentBuild.version))
    exit(0)
default:
    break
}

#if os(macOS)
if command.needsRoot && geteuid() != 0 {
    let again = CommandLine.arguments.dropFirst().map { $0.contains(" ") ? "\"\($0)\"" : $0 }.joined(separator: " ")
    FileHandle.standardError.write(Data("macpeek-agent: this needs administrator rights. Run: sudo macpeek-agent \(again)\n".utf8))
    exit(77)
}
exit(await Commands(paths: .standard()).run(command))
#else
FileHandle.standardError.write(Data("macpeek-agent runs on macOS.\n".utf8))
exit(1)
#endif

import Foundation
import MacPeekPluginKit

// The smallest useful peek, used by the tests: a counter widget and two tools.
let peek = Peek()
var count = 0

peek.widget("counter") { size in
    count += 1
    if size == .s { return [.stat(title: "Renders", value: "\(count)")] }
    return [.stat(title: "Renders", value: "\(count)", tone: .accent),
            .list(title: "Items", items: [ListItem(id: "a", title: "Alpha", action: "reset", actionTitle: "Reset")])]
}

peek.tool("echo") { arguments in
    .text("Echo: \(arguments.string("message") ?? "")", data: ["message": arguments.string("message") ?? ""])
}

peek.tool("reset") { _ in
    count = 0
    return .text("Reset")
}

peek.tool("fail") { _ in
    struct Failure: Error, CustomStringConvertible { var description: String { "It failed on purpose" } }
    throw Failure()
}

peek.run()

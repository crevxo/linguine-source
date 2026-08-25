import Foundation
let cmd = CommandLine.arguments.count > 1 ? CommandLine.arguments[1] : "cancel"
DistributedNotificationCenter.default().postNotificationName(
    Notification.Name("com.linguine.command"), object: cmd, deliverImmediately: true)

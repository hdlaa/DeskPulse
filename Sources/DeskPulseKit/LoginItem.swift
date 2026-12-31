import AppKit
import ServiceManagement

// UI tests use an in-memory service so they never edit the user's login items.
protocol LoginItemService {
    var status: SMAppService.Status { get }
    func register() throws
    func unregister() throws
}

extension SMAppService: LoginItemService {}

@MainActor
final class LoginItem: NSObject {
    private let service: LoginItemService

    init(service: LoginItemService) {
        self.service = service
    }

    func menuItem() -> NSMenuItem {
        let item = NSMenuItem(title: "开机自动启动", action: #selector(toggle(_:)), keyEquivalent: "")
        item.target = self
        // The user can change this in System Settings while DeskPulse is running.
        let status = service.status
        item.state = status == .enabled ? .on : .off
        if status == .requiresApproval {
            item.subtitle = "点按前往系统设置允许"
        }
        return item
    }

    @objc private func toggle(_ sender: NSMenuItem) {
        let enable = sender.state != .on
        let status = service.status
        guard enable != (status == .enabled) else { return }
        if status == .requiresApproval {
            SMAppService.openSystemSettingsLoginItems()
            return
        }

        do {
            if enable {
                try service.register()
            } else {
                try service.unregister()
            }
            if enable && service.status == .requiresApproval { showSettingsPrompt() }
        } catch {
            showSettingsPrompt(error: error)
        }
    }

    private func showSettingsPrompt(error: Error? = nil) {
        let alert = NSAlert()
        if service.status == .requiresApproval {
            alert.messageText = "需要允许 DeskPulse 在登录时启动"
            alert.informativeText = "请前往「登录项与扩展」，允许 DeskPulse 在登录时打开。"
        } else {
            alert.messageText = "无法更改开机自动启动设置"
            alert.informativeText = [error?.localizedDescription, "你可以在「登录项与扩展」中手动添加或移除 DeskPulse。"]
                .compactMap { $0 }.joined(separator: "\n")
        }
        alert.addButton(withTitle: "打开系统设置")
        alert.addButton(withTitle: "取消")
        NSApp.activate()
        if alert.runModal() == .alertFirstButtonReturn {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}

import AppKit
import Combine
import GuoDuoKit
import SwiftUI

// MARK: - 手机遥控二维码

public struct RemoteQRView: View {
    @ObservedObject public var state: AppState
    public var onBack: (() -> Void)?
    @State private var copied = false

    public init(state: AppState, onBack: (() -> Void)? = nil) {
        self.state = state
        self.onBack = onBack
    }

    public var body: some View {
        VStack(spacing: 20) {
            HStack {
                Button {
                    if let onBack { onBack() } else { state.goBack() }
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.system(size: 12))
                        .foregroundStyle(Color.rmText)
                        .padding(.horizontal, 10).frame(height: 28)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 7))
                        .overlay(RoundedRectangle(cornerRadius: 7).stroke(Color.rmBorder, lineWidth: 1))
                }.buttonStyle(.plain)
                Spacer()
            }
            Text("手机遥控").font(.system(size: 22, weight: .bold)).foregroundStyle(Color.rmText)
            if let url = state.remoteURL {
                let qrText = Self.qrAddress(base: url.absoluteString)
                if let qr = Self.qrImage(for: qrText) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 240, height: 240)
                        .padding(16)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16))
                }
                Text("手机与 Mac 在同一 Wi‑Fi 下，扫码即可遥控播放、选剧与打字。")
                    .font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                HStack {
                    Text(url.absoluteString).font(.system(size: 11)).textSelection(.enabled)
                        .foregroundStyle(Color.rmText)
                    Button(copied ? "已复制" : "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(qrText, forType: .string)
                        copied = true
                    }.buttonStyle(RMGhostButtonStyle())
                }
            } else {
                Text("局域网地址不可用，请检查网络连接。").foregroundStyle(Color.rmSecondary)
            }
            Spacer()
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    /// 拼接遥控页地址的 hash，不能用 appendingPathComponent（会把 # 编码成 %23 导致手机 404）。
    static func qrAddress(base: String) -> String {
        if base.contains("#") { return base }
        return base + "#remote"
    }

    static func qrImage(for text: String) -> NSImage? {
        guard let data = text.data(using: .utf8),
              let filter = CIFilter(name: "CIQRCodeGenerator") else { return nil }
        filter.setValue(data, forKey: "inputMessage")
        filter.setValue("M", forKey: "inputCorrectionLevel")
        guard let ci = filter.outputImage else { return nil }
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: 8, y: 8))
        let rep = NSCIImageRep(ciImage: scaled)
        let image = NSImage(size: rep.size)
        image.addRepresentation(rep)
        return image
    }
}

// MARK: - 手机遥控二维码（弹出小窗）

public struct RemoteQRPopupView: View {
    @ObservedObject public var state: AppState
    @State private var copied = false

    public init(state: AppState) { self.state = state }

    public var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(LinearGradient(colors: [Color.accentColor, Color.accentColor.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: "qrcode").font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                }
                .frame(width: 34, height: 34)
                VStack(alignment: .leading, spacing: 2) {
                    Text("手机遥控").font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.rmText)
                    Text("手机与 Mac 同一 Wi-Fi，扫码即可遥控").font(.system(size: 11)).foregroundStyle(Color.rmSecondary)
                }
                Spacer()
                Button {
                    NSApp.keyWindow?.performClose(nil)
                } label: {
                    Image(systemName: "xmark").font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.rmSecondary)
                        .frame(width: 26, height: 26)
                        .background(Color.rmSurface, in: Circle())
                        .overlay(Circle().stroke(Color.rmBorder, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .help("关闭")
            }
            if let url = state.remoteURL {
                let qrText = RemoteQRView.qrAddress(base: url.absoluteString)
                if let qr = RemoteQRView.qrImage(for: qrText) {
                    Image(nsImage: qr)
                        .interpolation(.none)
                        .resizable()
                        .frame(width: 226, height: 226)
                        .padding(12)
                        .background(.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
                }
                Text("手机与 Mac 在同一 Wi‑Fi 下，扫码即可遥控播放、选剧与打字。")
                    .font(.system(size: 11.5)).foregroundStyle(Color.rmSecondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Text(url.absoluteString)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(Color.rmText)
                        .textSelection(.enabled)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10).frame(height: 30)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.rmSurface, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(Color.rmBorder, lineWidth: 1))
                    Button(copied ? "已复制 ✓" : "复制") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(qrText, forType: .string)
                        copied = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { copied = false }
                    }
                    .buttonStyle(RMGhostButtonStyle())
                    Button {
                        if let u = URL(string: qrText) { NSWorkspace.shared.open(u) }
                    } label: {
                        Label("打开", systemImage: "arrow.up.right.square")
                    }
                    .buttonStyle(RMGhostButtonStyle())
                }
            } else {
                VStack(spacing: 8) {
                    Image(systemName: "wifi.exclamationmark").font(.system(size: 26)).foregroundStyle(Color.rmSecondary)
                    Text("局域网地址不可用，请检查网络连接。").font(.system(size: 12)).foregroundStyle(Color.rmSecondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 24)
            }
            Spacer(minLength: 0)
        }
        .padding(18)
        .frame(width: 360, height: 470)
        .background(Color.rmCanvas)
    }
}

@MainActor
public final class RemoteQRWindowController: NSObject, NSWindowDelegate {
    public static let shared = RemoteQRWindowController()
    private var panel: NSPanel?

    public func show(state: AppState) {
        if let panel {
            NSApp.activate(ignoringOtherApps: true)
            panel.makeKeyAndOrderFront(nil)
            return
        }
        let p = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 360, height: 470),
                        styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
        p.title = "手机遥控"
        p.titleVisibility = .hidden
        p.titlebarAppearsTransparent = true
        p.isMovableByWindowBackground = true
        p.isReleasedWhenClosed = false
        p.isFloatingPanel = true
        p.hidesOnDeactivate = false
        p.level = .floating
        p.collectionBehavior = [.fullScreenAuxiliary, .moveToActiveSpace]
        p.contentViewController = NSHostingController(rootView: RemoteQRPopupView(state: state))
        p.setContentSize(NSSize(width: 360, height: 470))
        p.center()
        panel = p
        NSApp.activate(ignoringOtherApps: true)
        p.makeKeyAndOrderFront(nil)
    }

    public func close() {
        panel?.orderOut(nil)
    }
}

/// 详情页「选择集数下载」弹窗。

import Foundation
import Network

/// Local LAN HTTP server on port 48920 serving `/obs` widget & `/api/obs/state`
/// for OBS Studio Browser Source when Meowsic PRE + OBS Mode is enabled.
@MainActor
final class ObsOverlayServer: ObservableObject {
    @Published private(set) var isRunning = false
    @Published private(set) var overlayUrl: String = "http://127.0.0.1:48920/obs"

    private let port: UInt16 = 48920
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.nhaccuatoi.meowsic.obs")

    var stateProvider: (() -> [String: Any])?

    func syncRunningState(enabled: Bool) {
        if enabled {
            startIfNeeded()
        } else {
            stop()
        }
    }

    func startIfNeeded() {
        guard listener == nil else {
            updateOverlayUrl()
            return
        }
        do {
            let nwPort = NWEndpoint.Port(rawValue: port)!
            let newListener = try NWListener(using: .tcp, on: nwPort)
            newListener.newConnectionHandler = { [weak self] conn in
                self?.handleConnection(conn)
            }
            newListener.stateUpdateHandler = { [weak self] state in
                Task { @MainActor in
                    guard let self else { return }
                    if case .ready = state {
                        self.isRunning = true
                        self.updateOverlayUrl()
                    } else if case .failed = state {
                        self.isRunning = false
                    }
                }
            }
            newListener.start(queue: queue)
            self.listener = newListener
            updateOverlayUrl()
        } catch {
            isRunning = false
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
        isRunning = false
    }

    private func updateOverlayUrl() {
        let ip = Self.localWiFiIPv4() ?? "127.0.0.1"
        overlayUrl = "http://\(ip):\(port)/obs"
    }

    nonisolated private func handleConnection(_ conn: NWConnection) {
        conn.start(queue: queue)
        conn.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, _, _ in
            guard let self else { conn.cancel(); return }
            let req = data.flatMap { String(data: $0, encoding: .utf8) } ?? ""
            let firstLine = req.components(separatedBy: "\r\n").first ?? ""
            let path = firstLine.components(separatedBy: " ").dropFirst().first ?? "/"

            if path.hasPrefix("/api/obs/state") {
                Task { @MainActor in
                    let payload = self.stateProvider?() ?? ["isPlaying": false]
                    let jsonData = (try? JSONSerialization.data(withJSONObject: payload)) ?? Data("{}".utf8)
                    self.sendResponse(conn: conn, status: "200 OK", contentType: "application/json; charset=utf-8", body: jsonData)
                }
            } else {
                let htmlData = Data(Self.obsHtmlWidget.utf8)
                self.sendResponse(conn: conn, status: "200 OK", contentType: "text/html; charset=utf-8", body: htmlData)
            }
        }
    }

    nonisolated private func sendResponse(conn: NWConnection, status: String, contentType: String, body: Data) {
        let header = "HTTP/1.1 \(status)\r\nContent-Type: \(contentType)\r\nAccess-Control-Allow-Origin: *\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n"
        var full = Data(header.utf8)
        full.append(body)
        conn.send(content: full, completion: .contentProcessed { _ in conn.cancel() })
    }

    static func localWiFiIPv4() -> String? {
        var address: String?
        var ifaddr: UnsafeMutablePointer<ifaddrs>?
        if getifaddrs(&ifaddr) == 0, let firstAddr = ifaddr {
            defer { freeifaddrs(ifaddr) }
            for ptr in sequence(first: firstAddr, next: { $0.pointee.ifa_next }) {
                let interface = ptr.pointee
                let addrFamily = interface.ifa_addr.pointee.sa_family
                if addrFamily == UInt8(AF_INET) {
                    let name = String(cString: interface.ifa_name)
                    if name == "en0" || name == "en1" {
                        var hostname = [CChar](repeating: 0, count: Int(NI_MAXHOST))
                        if getnameinfo(interface.ifa_addr, socklen_t(interface.ifa_addr.pointee.sa_len), &hostname, socklen_t(hostname.count), nil, 0, NI_NUMERICHOST) == 0 {
                            address = String(cString: hostname)
                            if name == "en0" { break }
                        }
                    }
                }
            }
        }
        return address
    }

    nonisolated private static let obsHtmlWidget = """
    <!DOCTYPE html>
    <html lang="vi">
    <head>
      <meta charset="UTF-8" />
      <meta name="viewport" content="width=device-width, initial-scale=1.0" />
      <title>Meowsic OBS Overlay</title>
      <style>
        * { box-sizing: border-box; margin: 0; padding: 0; }
        html, body { background: transparent; font-family: -apple-system, 'Be Vietnam Pro', sans-serif; color: #eef2f7; overflow: hidden; }
        .widget {
          width: 600px; height: 136px; margin: 10px;
          border-radius: 22px; padding: 14px 18px;
          display: flex; align-items: center; gap: 16px;
          background: rgba(14, 18, 26, 0.78);
          backdrop-filter: blur(22px) saturate(160%);
          border: 1px solid rgba(255,255,255,0.16);
          box-shadow: 0 18px 40px rgba(0,0,0,0.45);
          transition: opacity .3s ease, transform .3s ease;
        }
        .widget.hidden-paused { opacity: 0; transform: translateY(10px); }
        .widget.style-DARK { background: #10141c; backdrop-filter: none; }
        .widget.style-LIQUID_GLASS, .widget.style-SPATIAL_3D {
          background: linear-gradient(135deg, rgba(255,255,255,0.16), rgba(16,22,34,0.68));
          border-color: rgba(var(--accent-rgb, 52,199,123), 0.45);
        }
        .widget.style-WARM_GLASS {
          background: linear-gradient(135deg, rgba(255,244,234,0.88), rgba(247,225,205,0.82));
          color: #2b1a12; border-color: rgba(217,107,78,0.4);
        }
        .widget.style-COMPACT { height: 96px; width: 480px; padding: 10px 14px; border-radius: 16px; }
        .art { width: 104px; height: 104px; border-radius: 14px; object-fit: cover; flex-shrink: 0; background: #1d2532; }
        .style-COMPACT .art { width: 72px; height: 72px; border-radius: 10px; }
        .meta { flex: 1; min-width: 0; }
        .title { font-size: 20px; font-weight: 800; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .artist { font-size: 14px; opacity: 0.75; margin-top: 3px; white-space: nowrap; overflow: hidden; text-overflow: ellipsis; }
        .bar-wrap { margin-top: 14px; display: flex; align-items: center; gap: 10px; font-size: 12px; font-variant-numeric: tabular-nums; opacity: 0.85; }
        .bar { flex: 1; height: 5px; border-radius: 99px; background: rgba(255,255,255,0.15); overflow: hidden; }
        .fill { height: 100%; width: 0%; background: var(--accent, #34c77b); border-radius: 99px; transition: width 0.35s linear; }
      </style>
    </head>
    <body>
      <div id="w" class="widget">
        <img id="art" class="art" src="" alt="" />
        <div class="meta">
          <div id="title" class="title">Chưa phát nhạc</div>
          <div id="artist" class="artist">Meowsic iOS</div>
          <div class="bar-wrap">
            <span id="tcur">00:00</span>
            <div class="bar"><div id="fill" class="fill"></div></div>
            <span id="tdur">00:00</span>
          </div>
        </div>
      </div>
      <script>
        function fmt(ms) {
          const s = Math.max(0, Math.floor(ms / 1000));
          const m = Math.floor(s / 60);
          const r = s % 60;
          return String(m).padStart(2,'0') + ':' + String(r).padStart(2,'0');
        }
        async function poll() {
          try {
            const st = await (await fetch('/api/obs/state')).json();
            const w = document.getElementById('w');
            w.className = 'widget style-' + (st.style || 'SYNC') + (st.hideWhenPaused && !st.isPlaying ? ' hidden-paused' : '');
            if (st.accentHex) document.documentElement.style.setProperty('--accent', st.accentHex);
            document.getElementById('title').textContent = st.title || 'Meowsic';
            document.getElementById('artist').textContent = st.artist || 'Sẵn sàng';
            if (st.thumbnailUrl) document.getElementById('art').src = st.thumbnailUrl;
            const dur = Math.max(1, st.durationMs || 0);
            const pos = Math.min(dur, Math.max(0, st.positionMs || 0));
            document.getElementById('fill').style.width = ((pos / dur) * 100).toFixed(1) + '%';
            document.getElementById('tcur').textContent = fmt(pos);
            document.getElementById('tdur').textContent = st.showRemainingTime ? ('-' + fmt(Math.max(0, dur - pos))) : fmt(dur);
          } catch {}
        }
        poll();
        setInterval(poll, 800);
      </script>
    </body>
    </html>
    """
}

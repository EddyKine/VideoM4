import SwiftUI
import AppKit
import Foundation

private enum M4Palette {
    static let page = Color(red: 0.055, green: 0.071, blue: 0.11)
    static let panel = Color(red: 0.098, green: 0.125, blue: 0.175)
    static let accent = Color(red: 0.34, green: 0.85, blue: 0.87)
    static let secondary = Color(red: 0.68, green: 0.73, blue: 0.80)
}

final class DownloadManager: ObservableObject {
    @Published var busy = false
    @Published var inspecting = false
    @Published var percent: Double = 0
    @Published var hasProgress = false
    @Published var status = "Listo para comenzar"
    @Published var videoTitle = ""
    @Published var channel = ""
    @Published var duration = ""
    @Published var logs: [String] = []
    @Published var lastDownloadPath = ""
    @Published var outputFolder: URL = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? FileManager.default.homeDirectoryForCurrentUser

    private var activeProcess: Process?
    private var wasCancelled = false
    @Published private(set) var lastURL = ""

    private var binFolder: URL? {
        Bundle.main.resourceURL?.appendingPathComponent("bin", isDirectory: true)
    }

    private func executable(_ name: String) -> URL? {
        guard let folder = binFolder else { return nil }
        let path = folder.appendingPathComponent(name)
        return FileManager.default.isExecutableFile(atPath: path.path) ? path : nil
    }

    private var dependenciesAvailable: Bool {
        executable("yt-dlp") != nil && executable("ffmpeg") != nil && executable("ffprobe") != nil && executable("deno") != nil
    }

    func validateResources() {
        if !dependenciesAvailable {
            status = "Faltan motores internos. Reconstruye VideoM4 con el instalador incluido."
        }
    }

    func validYouTubeURL(_ text: String) -> URL? {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              let host = url.host?.lowercased() else { return nil }
        let allowed = ["youtube.com", "youtu.be", "youtube-nocookie.com"]
        guard allowed.contains(where: { host == $0 || host.hasSuffix("." + $0) }) else { return nil }
        return url
    }

    func chooseFolder() {
        guard !busy else { return }
        let panel = NSOpenPanel()
        panel.title = "Selecciona la carpeta donde guardar los archivos"
        panel.prompt = "Elegir carpeta"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = outputFolder
        if panel.runModal() == .OK, let chosen = panel.url {
            outputFolder = chosen
        }
    }

    private func coreArguments() -> [String]? {
        guard let deno = executable("deno"), let ffmpegDir = binFolder else { return nil }
        return [
            "--ignore-config",
            "--no-playlist",
            "--no-overwrites",
            "--no-color",
            "--js-runtimes", "deno:\(deno.path)",
            "--ffmpeg-location", ffmpegDir.path,
            "--no-check-formats"
        ]
    }

    func inspect(_ raw: String) {
        guard !busy else { return }
        guard let url = validYouTubeURL(raw) else {
            status = "Introduce un enlace HTTPS válido de YouTube."
            return
        }
        guard dependenciesAvailable, var args = coreArguments() else {
            validateResources(); return
        }
        busy = true
        inspecting = true
        hasProgress = false
        percent = 0
        videoTitle = ""
        channel = ""
        duration = ""
        logs = []
        status = "Analizando información del video…"
        lastURL = url.absoluteString
        wasCancelled = false
        args += [
            "--skip-download",
            "--no-warnings",
            "--print", "TITLE:%(title)s",
            "--print", "CHANNEL:%(channel)s",
            "--print", "DURATION:%(duration_string)s",
            "--", url.absoluteString
        ]
        launch(arguments: args, analysis: true)
    }

    func download(_ raw: String, audioOnly: Bool, maxHeight: Int) {
        guard !busy else { return }
        guard let url = validYouTubeURL(raw) else {
            status = "Introduce un enlace HTTPS válido de YouTube."
            return
        }
        guard dependenciesAvailable, var args = coreArguments() else {
            validateResources(); return
        }
        guard FileManager.default.isWritableFile(atPath: outputFolder.path) else {
            status = "La carpeta elegida no permite escritura. Selecciona otra."
            return
        }
        busy = true
        inspecting = false
        hasProgress = false
        percent = 0
        wasCancelled = false
        logs = []
        lastDownloadPath = ""
        lastURL = url.absoluteString
        status = audioOnly ? "Preparando descarga de audio M4A…" : "Preparando descarga de video…"
        args += [
            "--newline", "--progress",
            "--progress-template", "download:PROGRESS:%(progress._percent_str)s",
            "--concurrent-fragments", "4",
            "--windows-filenames",
            "-o", outputFolder.appendingPathComponent("%(title).170B [%(id)s].%(ext)s").path
        ]
        if audioOnly {
            args += [
                "-f", "ba[ext=m4a]/ba[acodec^=mp4a]/ba",
                "--extract-audio", "--audio-format", "m4a"
            ]
        } else {
            let selected = [2160, 1440, 1080, 720, 480, 360].contains(maxHeight) ? maxHeight : 2160
            args += [
                "-f", "bv[height<=\(selected)]+ba/b[height<=\(selected)]",
                "--merge-output-format", "mp4/mkv"
            ]
        }
        args += ["--", url.absoluteString]
        launch(arguments: args, analysis: false)
    }

    private func launch(arguments: [String], analysis: Bool) {
        guard let binary = executable("yt-dlp"), let binFolder = binFolder else {
            busy = false
            status = "No se encuentra el motor yt-dlp dentro de la aplicación."
            return
        }
        let process = Process()
        let output = Pipe()
        process.executableURL = binary
        process.arguments = arguments
        process.standardOutput = output
        process.standardError = output
        var environment = ProcessInfo.processInfo.environment
        environment["PATH"] = binFolder.path + ":/usr/bin:/bin:/usr/sbin:/sbin"
        environment["NO_COLOR"] = "1"
        process.environment = environment
        do {
            try process.run()
        } catch {
            busy = false
            inspecting = false
            status = "No se pudo iniciar el motor: \(error.localizedDescription)"
            return
        }
        activeProcess = process
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let handle = output.fileHandleForReading
            var partial = Data()
            while true {
                let data = handle.availableData
                if data.isEmpty { break }
                partial.append(data)
                while let delimiter = partial.firstIndex(of: 10) {
                    let lineData = partial.prefix(upTo: delimiter)
                    partial.removeSubrange(...delimiter)
                    let line = String(decoding: lineData, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                    DispatchQueue.main.async { [weak self] in self?.receiveLine(line, analysis: analysis) }
                }
            }
            if !partial.isEmpty {
                let line = String(decoding: partial, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
                DispatchQueue.main.async { [weak self] in self?.receiveLine(line, analysis: analysis) }
            }
            process.waitUntilExit()
            let result = process.terminationStatus
            DispatchQueue.main.async { [weak self] in self?.finish(exitCode: result, analysis: analysis) }
        }
    }

    private func receiveLine(_ line: String, analysis: Bool) {
        guard !line.isEmpty else { return }
        if analysis {
            if line.hasPrefix("TITLE:") { videoTitle = String(line.dropFirst(6)); return }
            if line.hasPrefix("CHANNEL:") { channel = String(line.dropFirst(8)); return }
            if line.hasPrefix("DURATION:") { duration = String(line.dropFirst(9)); return }
        }
        if line.hasPrefix("PROGRESS:") {
            let value = line.dropFirst(9).trimmingCharacters(in: .whitespacesAndNewlines)
            let numeric = value.replacingOccurrences(of: "%", with: "").trimmingCharacters(in: .whitespaces)
            if let number = Double(numeric) {
                percent = min(1, max(0, number / 100))
                hasProgress = true
                status = "Descargando: \(Int(percent * 100)) %"
            }
            return
        }
        if line.hasPrefix("[Merger]") || line.hasPrefix("[ExtractAudio]") || line.hasPrefix("[VideoRemuxer]") {
            status = "Procesando y guardando archivo…"
        }
        if line.hasPrefix("[download] Destination:") {
            status = "Guardando datos…"
        }
        if line.hasPrefix("/") && !analysis {
            lastDownloadPath = line
        }
        logs.append(line)
        if logs.count > 35 { logs.removeFirst(logs.count - 35) }
    }

    private func finish(exitCode: Int32, analysis: Bool) {
        activeProcess = nil
        busy = false
        inspecting = false
        if wasCancelled {
            status = "Operación cancelada. Puedes reanudar iniciando una nueva descarga."
            wasCancelled = false
            return
        }
        if exitCode == 0 {
            if analysis {
                status = videoTitle.isEmpty ? "Enlace analizado. Puedes descargarlo." : "Video encontrado. Elige una calidad y descarga."
            } else {
                percent = 1
                hasProgress = true
                status = "¡Descarga finalizada! Revisa la carpeta de destino."
                NSSound(named: NSSound.Name("Glass"))?.play()
            }
        } else {
            let recentError = logs.reversed().first(where: { $0.contains("ERROR:") })
            status = recentError.map { String($0.suffix(250)) } ?? "No se pudo completar la operación (código \(exitCode))."
        }
    }

    func cancel() {
        guard busy, let process = activeProcess else { return }
        wasCancelled = true
        status = "Cancelando…"
        if process.isRunning { process.terminate() }
    }

    func revealFolder() {
        NSWorkspace.shared.open(outputFolder)
    }
}

struct ContentView: View {
    @StateObject private var manager = DownloadManager()
    @State private var url = ""
    @State private var format = 0
    @State private var quality = 2160
    @State private var showTechnical = false

    private let qualities: [(Int, String)] = [
        (2160, "4K · 2160p (o menor)"),
        (1440, "2K · 1440p (o menor)"),
        (1080, "Full HD · 1080p (o menor)"),
        (720, "HD · 720p (o menor)"),
        (480, "SD · 480p (o menor)"),
        (360, "360p (o menor)")
    ]

    var body: some View {
        ZStack {
            M4Palette.page.ignoresSafeArea()
            RadialGradient(colors: [M4Palette.accent.opacity(0.12), .clear], center: .topTrailing, startRadius: 10, endRadius: 580)
                .ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    urlBox
                    modeBox
                    folderBox
                    controls
                    progressBox
                    if showTechnical { logBox }
                    footer
                }
                .padding(30)
                .frame(maxWidth: 770)
                .frame(maxWidth: .infinity)
            }
        }
        .frame(minWidth: 650, minHeight: 620)
        .preferredColorScheme(.dark)
        .onAppear { manager.validateResources() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 16) {
            ZStack {
                RoundedRectangle(cornerRadius: 19, style: .continuous)
                    .fill(LinearGradient(colors: [M4Palette.accent, Color(red: 0.20, green: 0.47, blue: 0.88)], startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 68, height: 68)
                Image(systemName: "arrow.down.to.line.compact")
                    .font(.system(size: 31, weight: .bold))
                    .foregroundColor(M4Palette.page)
            }
            VStack(alignment: .leading, spacing: 3) {
                Text("VideoM4")
                    .font(.system(size: 31, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text("DESCARGAS DE VIDEO Y AUDIO PARA MAC")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .tracking(1.7)
                    .foregroundStyle(M4Palette.secondary)
            }
            Spacer()
            Text("v1.0")
                .font(.system(size: 11, weight: .medium, design: .monospaced))
                .foregroundStyle(M4Palette.secondary)
                .padding(8)
                .background(Color.white.opacity(0.06), in: Capsule())
        }
    }

    private var urlBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("01", "Enlace de YouTube")
            HStack(spacing: 10) {
                Image(systemName: "link")
                    .foregroundStyle(M4Palette.accent)
                TextField("https://www.youtube.com/watch?v=...", text: $url)
                    .textFieldStyle(.plain)
                    .font(.system(size: 14))
                    .foregroundStyle(.white)
                    .onSubmit { manager.inspect(url) }
                Button("Pegar") {
                    if let pasted = NSPasteboard.general.string(forType: .string) {
                        url = pasted.trimmingCharacters(in: .whitespacesAndNewlines)
                    }
                }
                .buttonStyle(.bordered)
                .disabled(manager.busy)
                Button {
                    manager.inspect(url)
                } label: {
                    Image(systemName: "magnifyingglass")
                }
                .help("Analizar enlace")
                .buttonStyle(.bordered)
                .disabled(manager.busy || url.isEmpty)
            }
            .padding(14)
            .background(M4Palette.panel, in: RoundedRectangle(cornerRadius: 13))
            if !manager.videoTitle.isEmpty && manager.lastURL == url.trimmingCharacters(in: .whitespacesAndNewlines) {
                VStack(alignment: .leading, spacing: 5) {
                    Text(manager.videoTitle)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    HStack(spacing: 12) {
                        if !manager.channel.isEmpty { Label(manager.channel, systemImage: "person.crop.circle") }
                        if !manager.duration.isEmpty { Label(manager.duration, systemImage: "clock") }
                    }
                    .font(.caption)
                    .foregroundStyle(M4Palette.secondary)
                }
                .padding(13)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(M4Palette.panel.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private var modeBox: some View {
        VStack(alignment: .leading, spacing: 12) {
            sectionHeading("02", "Formato y calidad")
            HStack(spacing: 12) {
                choiceButton(icon: "film", title: "VIDEO", subtitle: "MP4 / MKV · hasta 4K", value: 0)
                choiceButton(icon: "waveform", title: "AUDIO", subtitle: "M4A · mejor pista", value: 1)
            }
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(format == 0 ? "Calidad máxima del video" : "Calidad del audio")
                        .font(.system(size: 13, weight: .semibold))
                    Text(format == 0 ? "Se conserva la mejor resolución disponible dentro del límite." : "Se mantiene el M4A original cuando está disponible.")
                        .font(.system(size: 11))
                        .foregroundStyle(M4Palette.secondary)
                }
                Spacer()
                if format == 0 {
                    Picker("Calidad", selection: $quality) {
                        ForEach(qualities, id: \.0) { item in
                            Text(item.1).tag(item.0)
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    .frame(width: 220)
                    .disabled(manager.busy)
                } else {
                    Text("M4A / AAC")
                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                        .foregroundStyle(M4Palette.accent)
                }
            }
            .padding(14)
            .background(M4Palette.panel, in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private var folderBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeading("03", "Guardar en")
            HStack(spacing: 12) {
                Image(systemName: "folder.fill")
                    .foregroundStyle(M4Palette.accent)
                Text(manager.outputFolder.path)
                    .font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button("Cambiar") { manager.chooseFolder() }
                    .buttonStyle(.bordered)
                    .disabled(manager.busy)
            }
            .padding(14)
            .background(M4Palette.panel, in: RoundedRectangle(cornerRadius: 13))
        }
    }

    private var controls: some View {
        HStack(spacing: 12) {
            Button {
                manager.download(url, audioOnly: format == 1, maxHeight: quality)
            } label: {
                Label(manager.busy ? "Trabajando…" : "Descargar \(format == 1 ? "audio M4A" : "video")", systemImage: "arrow.down.circle.fill")
                    .font(.system(size: 15, weight: .bold))
                    .frame(maxWidth: .infinity, minHeight: 34)
            }
            .buttonStyle(.borderedProminent)
            .tint(M4Palette.accent)
            .foregroundStyle(M4Palette.page)
            .disabled(manager.busy || url.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            if manager.busy {
                Button("Cancelar") { manager.cancel() }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
            }
            Button { manager.revealFolder() } label: {
                Image(systemName: "folder")
                    .frame(width: 22, height: 34)
            }
            .buttonStyle(.bordered)
            .help("Abrir carpeta de descargas")
        }
    }

    private var progressBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: manager.busy ? "arrow.triangle.2.circlepath" : "checkmark.circle")
                    .foregroundStyle(M4Palette.accent)
                Text(manager.status)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                Spacer(minLength: 4)
                if manager.busy && !manager.hasProgress { ProgressView().controlSize(.small) }
            }
            if manager.hasProgress {
                ProgressView(value: manager.percent)
                    .tint(M4Palette.accent)
            }
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { showTechnical.toggle() }
            } label: {
                Label(showTechnical ? "Ocultar detalles técnicos" : "Ver detalles técnicos", systemImage: "terminal")
                    .font(.system(size: 11))
                    .foregroundStyle(M4Palette.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(M4Palette.panel, in: RoundedRectangle(cornerRadius: 13))
    }

    private var logBox: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(manager.logs.enumerated()), id: \.offset) { _, line in
                    Text(line)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .font(.system(size: 10, design: .monospaced))
        .foregroundStyle(M4Palette.secondary)
        .frame(height: 145)
        .padding(12)
        .background(Color.black.opacity(0.30), in: RoundedRectangle(cornerRadius: 12))
    }

    private var footer: some View {
        HStack(alignment: .top, spacing: 6) {
            Image(systemName: "lock.shield")
                .foregroundStyle(M4Palette.accent)
            Text("Herramientas integradas · Sin cuentas · Sin publicidad · Descarga solo contenido que tengas derecho a guardar.")
                .foregroundStyle(M4Palette.secondary)
        }
        .font(.system(size: 11))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func choiceButton(icon: String, title: String, subtitle: String, value: Int) -> some View {
        Button { format = value } label: {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 21, weight: .medium))
                    .foregroundStyle(format == value ? M4Palette.accent : M4Palette.secondary)
                    .frame(width: 31)
                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.system(size: 13, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                    Text(subtitle)
                        .font(.system(size: 11))
                        .foregroundStyle(M4Palette.secondary)
                }
                Spacer(minLength: 0)
            }
            .padding(15)
            .frame(maxWidth: .infinity)
            .background(format == value ? M4Palette.accent.opacity(0.10) : M4Palette.panel, in: RoundedRectangle(cornerRadius: 14))
            .overlay(RoundedRectangle(cornerRadius: 14).stroke(format == value ? M4Palette.accent : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
        .disabled(manager.busy)
    }

    private func sectionHeading(_ number: String, _ title: String) -> some View {
        HStack(spacing: 10) {
            Text(number)
                .font(.system(size: 11, weight: .bold, design: .monospaced))
                .foregroundStyle(M4Palette.accent)
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
        }
    }
}

@main
struct VideoM4App: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
        .windowStyle(.hiddenTitleBar)
        .windowResizability(.contentMinSize)
    }
}

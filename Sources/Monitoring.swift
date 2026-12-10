import AppKit
import SwiftUI
import UniformTypeIdentifiers

struct Trace: View {
  let values: [Double?], ceiling: Double, color: Color
  var body: some View {
    Canvas { ctx, size in
      var path = Path()
      var active = false
      for (i, n) in values.enumerated() {
        guard let n else {
          active = false
          continue
        }
        let p = CGPoint(
          x: size.width * CGFloat(i) / CGFloat(max(values.count - 1, 1)),
          y: size.height * (1 - max(0, min(n / ceiling, 1))))
        if active {
          path.addLine(to: p)
        } else {
          path.move(to: p)
          active = true
        }
      }
      for i in 0...2 {
        var grid = Path()
        let y = size.height * CGFloat(i) / 2
        grid.move(to: CGPoint(x: 0, y: y))
        grid.addLine(to: CGPoint(x: size.width, y: y))
        ctx.stroke(grid, with: .color(.secondary.opacity(0.13)), lineWidth: 1)
      }
      ctx.stroke(
        path, with: .color(color),
        style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
    }.accessibilityHidden(true)
  }
}
struct Meter: View {
  let title: String, value: String, history: [Double?], ceiling: Double, color: Color
  var body: some View {
    Panel {
      VStack(alignment: .leading, spacing: 9) {
        Text(title).foregroundStyle(.secondary)
        Text(value).font(.system(size: 25, weight: .medium, design: .rounded)).monospacedDigit()
        Trace(values: history, ceiling: ceiling, color: color).frame(height: 33)
      }
    }
  }
}
struct HUD: View {
  @ObservedObject var state: StateModel
  var body: some View {
    VStack(alignment: .leading, spacing: 6) {
      HStack {
        Circle().fill(green).frame(width: 6, height: 6)
        Text("MMM").bold()
        Spacer()
        Text("2 с").foregroundStyle(.secondary)
      }
      Text("CPU  " + unit(state.sample.cpu, "%") + "   GPU  " + unit(state.sample.gpu, "%"))
      Trace(values: state.history.map { $0[0] }, ceiling: 100, color: green).frame(height: 26)
      Text("RAM  " + gib(state.sample.used))
      Text(
        "SSD ↓ " + unit(state.sample.read, "MB/s", 1) + "  ↑ " + unit(state.sample.write, "MB/s", 1)
      )
      if let t = state.sample.temps.first { Text(t.name + "   " + unit(t.now, "°C", 1)) }
      ForEach(state.sample.fans.keys.sorted(), id: \.self) { k in
        Text(k + "  " + (state.sample.fans[k] ?? ""))
      }
    }.font(.system(size: 11, design: .monospaced)).padding(12).frame(width: 295).background(
      .regularMaterial)
  }
}
@MainActor final class GamePanel: ObservableObject {
  private var panel: NSPanel?
  @Published var visible = false
  @Published var message = ""
  func toggle(_ state: StateModel) {
    if visible {
      panel?.orderOut(nil)
      visible = false
      return
    }
    let p =
      panel
      ?? NSPanel(
        contentRect: NSRect(x: 30, y: 30, width: 295, height: 155),
        styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
    let host = NSHostingView(rootView: HUD(state: state))
    p.contentView = host
    p.setContentSize(NSSize(width: 295, height: max(150, host.fittingSize.height)))
    p.level = .statusBar
    p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
    p.hidesOnDeactivate = false
    p.isFloatingPanel = true
    p.ignoresMouseEvents = true
    if let frame = NSScreen.main?.visibleFrame {
      p.setFrameTopLeftPoint(NSPoint(x: frame.minX + 18, y: frame.maxY - 12))
    }
    p.orderFrontRegardless()
    panel = p
    visible = true
  }
  func game(_ state: StateModel) {
    let picker = NSOpenPanel()
    picker.allowedContentTypes = [.applicationBundle]
    picker.directoryURL = URL(fileURLWithPath: "/Applications")
    picker.prompt = "Запустить с HUD"
    guard picker.runModal() == .OK, let url = picker.url else { return }
    if let id = Bundle(url: url)?.bundleIdentifier,
      !NSRunningApplication.runningApplications(withBundleIdentifier: id).isEmpty
    {
      message = "Закройте игру и запустите её из MMM, чтобы применить Metal HUD."
      return
    }
    let conf = NSWorkspace.OpenConfiguration()
    conf.environment = ["MTL_HUD_ENABLED": "1"]
    NSWorkspace.shared.openApplication(at: url, configuration: conf) { app, error in
      DispatchQueue.main.async {
        if let error {
          self.message = error.localizedDescription
          return
        }
        self.message = "Запущено: " + (app?.localizedName ?? url.lastPathComponent)
        if !self.visible { self.toggle(state) }
      }
    }
  }
}
struct Monitoring: View {
  @ObservedObject var state: StateModel
  @ObservedObject var game: GamePanel
  @ViewState var allProcesses = false
  @ViewState var allSensors = false
  @ViewState var sort = "CPU"
  @ViewState var report = ""
  @ViewState var capturing = false
  var body: some View {
    let s = state.sample
    let primarySensors = ["Процессор", "Графика", "Память", "Аккумулятор"].compactMap { group in
      s.temps.first { $0.group == group }
    }
    VStack(alignment: .leading, spacing: 15) {
      LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
        Meter(
          title: "Процессор", value: unit(s.cpu, "%"), history: state.history.map { $0[0] },
          ceiling: 100, color: green)
        Meter(
          title: "Графика", value: unit(s.gpu, "%"), history: state.history.map { $0[1] },
          ceiling: 100, color: .purple.opacity(0.65))
        Meter(
          title: "Занятая память", value: gib(s.used), history: state.history.map { $0[2] },
          ceiling: 100, color: .brown)
        Meter(
          title: "SSD · чтение / запись, MB/s",
          value: unit(s.read, "", 1) + " / " + unit(s.write, "", 1),
          history: state.history.map { $0[3] },
          ceiling: max(1, state.history.compactMap { $0[3] }.max() ?? 1), color: .orange)
      }
      Text("Шаг 2 с · до 3 минут истории. График SSD показывает чтение относительно пика в окне.")
        .font(.caption).foregroundStyle(.secondary)
      Panel {
        VStack(alignment: .leading) {
          SectionTitle(title: "Объединённая память")
          DataRow(k: "Физическая память", v: gib(state.mac.ram))
          DataRow(k: "Кэшированные файлы", v: gib(s.cached))
          DataRow(k: "Занято в свопе", v: gib(s.swap))
          DataRow(k: "В использовании графическим драйвером", v: gib(s.gpuBytes))
          Text(
            "CPU и GPU могут обращаться к одним страницам. Вычитание памяти драйвера из общей занятой памяти не даёт расход CPU."
          ).font(.caption).foregroundStyle(.secondary)
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 6) {
          HStack {
            SectionTitle(title: "Процессы")
            Spacer()
            Picker("Сортировка", selection: $sort) {
              Text("CPU").tag("CPU")
              Text("Память").tag("RAM")
            }.labelsHidden().pickerStyle(.segmented).frame(width: 135)
          }
          let rows = sort == "CPU" ? s.processes : s.processes.sorted { $0.rss > $1.rss }
          if rows.isEmpty { Text("Список процессов недоступен").foregroundStyle(.secondary) }
          ForEach(allProcesses ? rows : Array(rows.prefix(3))) { row in
            HStack {
              VStack(alignment: .leading, spacing: 3) {
                Text(row.name).fontWeight(.medium).lineLimit(1)
                Text("\(row.executable) · PID \(row.id)").font(.caption).foregroundStyle(.secondary)
                  .lineLimit(1)
              }.padding(.vertical, 6)
              Spacer()
              Text(unit(row.cpu, "%", 1)).monospacedDigit()
              Text(gib(row.rss)).frame(width: 100, alignment: .trailing)
            }
          }
          Text(
            "CPU измеряется между обновлениями. 100% соответствует одному ядру. Память — резидентный объём RSS."
          )
          .font(.caption).foregroundStyle(.secondary)
          if rows.count > 3 {
            Button(allProcesses ? "Свернуть" : "Все процессы (\(rows.count))") {
              allProcesses.toggle()
            }
          }
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 6) {
          SectionTitle(title: "Температуры и охлаждение")
          if s.temps.isEmpty {
            Text("Датчики температуры недоступны").foregroundStyle(.secondary)
          } else {
            HStack {
              Text("Датчик")
              Spacer()
              Text("Сейчас   /   Средняя   /   Пик")
            }.font(.caption).foregroundStyle(.secondary)
            ForEach(
              allSensors
                ? s.temps : primarySensors.isEmpty ? Array(s.temps.prefix(3)) : primarySensors
            ) { t in
              DataRow(
                k: t.name,
                v: [t.now, t.average, t.peak].map { unit($0, "°C", 1) }.joined(separator: "   /   ")
              )
            }
            Text(
              "На сводке — самый горячий датчик каждой доступной категории. Средняя и пик рассчитаны с запуска MMM."
            ).font(
              .caption
            ).foregroundStyle(.secondary)
            if s.temps.count > (primarySensors.isEmpty ? 3 : primarySensors.count) {
              Button(allSensors ? "Свернуть" : "Все датчики (\(s.temps.count))") {
                allSensors.toggle()
              }
            }
          }
          if s.fans.isEmpty {
            Text(
              state.mac.spec?.name.contains("Air") == true
                ? "Пассивное охлаждение · вентиляторов нет" : "Обороты недоступны"
            ).foregroundStyle(.secondary)
          }
          ForEach(s.fans.keys.sorted(), id: \.self) { k in DataRow(k: k, v: s.fans[k] ?? "—") }
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 10) {
          SectionTitle(title: "Игровой оверлей")
          Text(
            "Панель MMM показывает нагрузку поверх игры. При запуске совместимой Metal-игры системный HUD добавляет FPS и график времени кадра."
          ).foregroundStyle(.secondary)
          HStack {
            Button(game.visible ? "Скрыть панель" : "Показать панель") { game.toggle(state) }
            Button("Запустить Metal-игру…") { game.game(state) }
          }
          if !game.message.isEmpty { Text(game.message).font(.caption) }
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 10) {
          SectionTitle(title: "Частоты и мощность")
          Text(
            "Односекундный замер Apple powermetrics. macOS запросит права администратора для этого замера. Значения мощности являются оценкой."
          ).foregroundStyle(.secondary)
          Button(capturing ? "Измерение…" : "Измерить с разрешением…") { power() }.disabled(
            capturing)
          if !report.isEmpty { Text(report).font(.caption.monospaced()).textSelection(.enabled) }
        }
      }
    }
  }
  func power() {
    capturing = true
    DispatchQueue.global(qos: .utility).async {
      let data = run(
        "/usr/bin/osascript",
        [
          "-e",
          "do shell script \"/usr/bin/powermetrics -i 1000 -n 1 -s cpu_power,gpu_power\" with administrator privileges",
        ])
      let lines =
        String(data: data ?? Data(), encoding: .utf8)?.components(separatedBy: .newlines).filter {
          $0.contains("Power:") || $0.contains("active frequency:")
        } ?? []
      DispatchQueue.main.async {
        capturing = false
        report =
          lines.isEmpty
          ? "Замер не получен. Доступ отменён или счётчики недоступны."
          : Date().formatted(date: .omitted, time: .standard) + "\n" + lines.joined(separator: "\n")
      }
    }
  }
}

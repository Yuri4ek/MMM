import AppKit
import SwiftUI

enum Page: String, CaseIterable, Identifiable {
  case device = "Характеристики"
  case monitor = "Мониторинг"
  case comparison = "Сравнение MacBook"
  case guide = "Бестиарий"
  case test = "Проверки"
  case about = "О приложении"
  var id: Self { self }
  var icon: String {
    switch self {
    case .device: return "laptopcomputer"
    case .monitor: return "waveform.path.ecg"
    case .comparison: return "rectangle.split.2x1"
    case .guide: return "books.vertical"
    case .test: return "stethoscope"
    case .about: return "info.circle"
    }
  }
}
struct Specs: View {
  @ObservedObject var state: StateModel
  @Binding var detail: String
  let jump: (Page) -> Void
  var body: some View {
    let m = state.mac
    VStack(alignment: .leading, spacing: 16) {
      if !detail.isEmpty {
        BackButton(title: "К характеристикам") { detail = "" }
        if detail == "Чип", let c = m.config {
          ChipDetails(chip: c, machine: state.mac)
        } else {
          Panel {
            VStack(alignment: .leading, spacing: 12) {
              Text(detail).font(.title.bold())
              switch detail {
              case "Чип":
                DataRow(k: "Чип", v: m.chip)
                DataRow(k: "CPU", v: String(m.cpu))
                DataRow(k: "GPU", v: m.gpu.map(String.init) ?? missing)
              case "Память":
                DataRow(k: "Установлено", v: gib(m.ram))
                DataRow(k: "Занято сейчас", v: gib(state.sample.used))
              case "SSD":
                DataRow(k: "Накопитель", v: m.disk ?? missing)
                DataRow(k: "Физический объём", v: unit(m.capacity.map { $0 / 1e9 }, "GB", 1))
              case "Аккумулятор":
                ForEach(state.sample.battery.keys.sorted(), id: \.self) { k in
                  DataRow(k: k, v: state.sample.battery[k] ?? "—")
                }
                ForEach(m.health.keys.sorted(), id: \.self) { k in
                  DataRow(k: k, v: m.health[k] ?? "—")
                }
                DataRow(k: "Наблюдение MMM", v: m.batteryHistory)
                Text("Замены до первого наблюдения можно проверить по истории обслуживания.").font(
                  .caption
                ).foregroundStyle(.secondary)
                Link(
                  "Детали и обслуживание · инструкция Apple ↗",
                  destination: URL(string: "https://support.apple.com/123123")!)
              case "Дисплей":
                if let screen = NSScreen.screens.first(where: { s in
                  guard
                    let id = s.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")]
                      as? NSNumber
                  else { return false }
                  return CGDisplayIsBuiltin(id.uint32Value) != 0
                }) {
                  DataRow(k: "Активный экран", v: screen.localizedName)
                  DataRow(
                    k: "Рабочее пространство",
                    v: "\(Int(screen.frame.width)) × \(Int(screen.frame.height)) пт")
                  DataRow(k: "Профиль цвета", v: screen.colorSpace?.localizedName ?? missing)
                  DataRow(
                    k: "Макс. частота по macOS",
                    v: unit(Double(screen.maximumFramesPerSecond), "Hz"))
                }
              case "Охлаждение":
                ForEach(state.sample.fans.keys.sorted(), id: \.self) { k in
                  DataRow(k: k, v: state.sample.fans[k] ?? "—")
                }
              default: EmptyView()
              }
              if let spec = m.spec, detail != "Чип" {
                Text("По спецификации модели").font(.headline)
                Facts(spec: spec, section: detail)
              }
              if ["Камера", "Микрофон", "Динамики"].contains(detail) {
                Button("Открыть проверки") { jump(.test) }
              }
            }
          }
        }
      } else {
        Button {
          detail = "Чип"
        } label: {
          Panel {
            HStack(spacing: 24) {
              ChipArt(name: m.chip.replacingOccurrences(of: "Apple ", with: ""))
              VStack(alignment: .leading, spacing: 8) {
                Text("СИСТЕМА НА ЧИПЕ").font(.caption.weight(.semibold)).tracking(1.5)
                  .foregroundStyle(.secondary)
                Text(m.chip.isEmpty ? "Apple silicon" : m.chip).font(
                  .system(size: 32, weight: .semibold))
                Text("\(m.cpu) ядер CPU  ·  " + (m.gpu.map { "\($0) ядер GPU" } ?? "GPU —"))
                  .foregroundStyle(.secondary)
              }
              Spacer()
              Image(systemName: "chevron.right").foregroundStyle(.tertiary)
            }
          }
        }.buttonStyle(.plain)
        SectionTitle(title: "Компоненты")
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
          ForEach(componentFields.indices, id: \.self) { i in
            let item = componentFields[i]
            Button {
              detail = item.0
            } label: {
              Panel {
                VStack(alignment: .leading, spacing: 12) {
                  HStack {
                    Image(systemName: item.1).font(.system(size: 18)).foregroundStyle(green)
                    Spacer()
                    Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                  }
                  Text(item.0).font(.headline)
                  Text(summary(item.0)).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                }
              }
            }.buttonStyle(.plain)
          }
        }
      }
    }
  }
  func summary(_ title: String) -> String {
    let m = state.mac
    let f = m.spec?.fields ?? [:]
    switch title {
    case "Память": return gib(m.ram)
    case "SSD": return m.disk ?? missing
    case "Дисплей": return [f["Панель"], f["Диагональ"]].compactMap { $0 }.joined(separator: " · ")
    case "Аккумулятор": return state.sample.battery["Заряд"] ?? missing
    case "Охлаждение":
      return m.spec.map { $0.name.contains("Air") ? "Пассивное" : "Активное" } ?? missing
    case "Корпус": return f["Масса"] ?? m.model
    default: return f[title] ?? missing
    }
  }
}
struct MainView: View {
  @StateObject var state = StateModel()
  @StateObject var game = GamePanel()
  @ViewState var page: Page = .device
  @ViewState var detail = ""
  func go(_ p: Page) {
    detail = ""
    page = p
  }
  var body: some View {
    HStack(spacing: 0) {
      VStack(alignment: .leading, spacing: 6) {
        HStack(spacing: 10) {
          Image(nsImage: NSApp.applicationIconImage).resizable().frame(width: 34, height: 34)
          Text("MMM").font(.system(size: 22, weight: .bold))
        }.padding(.bottom, 30)
        ForEach(Page.allCases.filter { $0 != .about }) { p in nav(p) }
        Spacer()
        nav(.about)
      }.padding(16).padding(.top, 12).frame(width: 218).background(Color.primary.opacity(0.045))
      if page == .test {
        Diagnostics().padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
      } else {
        ScrollViewReader { proxy in
          ScrollView {
            VStack(alignment: .leading, spacing: 18) {
              Color.clear.frame(height: 0).id("start")
              HStack {
                Text(page.rawValue).font(.system(size: 30, weight: .bold))
                Spacer()
                if page == .monitor {
                  Label("В реальном времени", systemImage: "waveform").font(.caption)
                    .foregroundStyle(
                      green)
                }
              }
              switch page {
              case .device:
                Text(state.mac.spec?.name ?? (state.loaded ? state.mac.model : "Чтение модели…"))
                  .foregroundStyle(.secondary)
                Specs(state: state, detail: $detail, jump: go)
              case .monitor: Monitoring(state: state, game: game)
              case .guide: Guide(state: state)
              case .comparison: NotebookComparison(state: state)
              case .test: EmptyView()
              case .about:
                Panel {
                  VStack(alignment: .leading, spacing: 12) {
                    Image(nsImage: NSApp.applicationIconImage).resizable().frame(
                      width: 85, height: 85)
                    Text("MMM").font(.largeTitle.bold())
                    Text("MacBook Monitoring Metrics")
                    Text("Версия 1.3.2 · Apple silicon · macOS Sonoma 14 и новее").foregroundStyle(
                      .secondary)
                    Text(
                      "Характеристики считываются на этом Mac. Справочник хранится локально и содержит ссылки на Apple и Geekbench. Камера и микрофон включаются на время выбранной проверки."
                    )
                  }
                }
              }
            }.padding(.horizontal, 28).padding(.bottom, 28).frame(
              maxWidth: 1100, alignment: .leading
            )
            .frame(maxWidth: .infinity)
          }.onChange(of: page) { _, _ in proxy.scrollTo("start", anchor: .top) }.onChange(
            of: detail
          ) { _, _ in proxy.scrollTo("start", anchor: .top) }
        }
      }
    }.tint(green).buttonStyle(LargeAction()).background(Color(nsColor: .windowBackgroundColor))
      .frame(minWidth: 820, minHeight: 555)
      .onAppear { state.start() }
  }
  func nav(_ p: Page) -> some View {
    Button {
      go(p)
    } label: {
      HStack(spacing: 11) {
        Image(systemName: p.icon).frame(width: 20)
        Text(p.rawValue)
        Spacer()
      }.padding(.horizontal, 13).frame(height: 48).contentShape(Rectangle()).background(
        page == p ? green.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 9))
    }.buttonStyle(.plain).foregroundStyle(page == p ? green : Color.primary)
  }
}
@main struct MMMApp: App {
  init() {
    if CommandLine.arguments.contains("--check") {
      let c = Catalog.shared
      var m = Machine()
      m.detect()
      let reader = Collector()
      _ = reader.sample()
      Thread.sleep(forTimeInterval: 1)
      let s = reader.sample()
      print(
        "models=\(c.models.count) bins=\(c.chips.count) machine=\(m.model) config=\(m.config?.id ?? missing) SSD=\(m.disk ?? missing) capacity=\(unit(m.capacity.map{$0/1e9},"GB"))"
      )
      print(
        "CPU=\(unit(s.cpu,"%")) GPU=\(unit(s.gpu,"%")) RAM=\(gib(s.used)) cache=\(gib(s.cached)) swap=\(gib(s.swap)) GPU memory=\(gib(s.gpuBytes)) read=\(unit(s.read,"MB/s",3)) write=\(unit(s.write,"MB/s",3)) temperatures=\(s.temps.count) battery=\(s.battery.count) processes=\(s.processes.count)"
      )
      let m1 = c.chips.first { $0.name == "M1" && $0.gpu == 7 }
      let m1GPU = c.gpuPeers.first { $0.name == "Apple M1" }
      let mobile = m1GPU.flatMap { gpu in
        c.mobileGPU.min { abs($0.score - gpu.score) < abs($1.score - gpu.score) }
      }
      let searchOK =
        searchMatches("м1про", in: "Apple M1 Pro")
        && searchMatches("мак бук эйр", in: "MacBook Air")
        && searchMatches("16гб", in: "MacBook Air 16 GB")
        && !searchMatches("M1 Ultra", in: "Apple M1 Pro")
      print(
        "M1 single=\(m1?.score ?? 0) multi=\(m1?.multi ?? 0) mobile=\(mobile?.name ?? missing) search=\(searchOK)"
      )
      print("Processes with CPU sample=\(s.processes.filter { $0.cpu != nil }.count)")
      let air = c.models.first { $0.ids.contains("MacBookAir10,1") }
      let nearest = air?.nearest(in: c.models)
      let comparisonOK =
        nearest?.ids.contains("Mac14,2") == true
        && c.models.allSatisfy { $0.fields["Чипы"] != nil && $0.fields["Год"] != nil }
      print("Nearest to M1 Air=\(nearest?.id ?? missing) comparison=\(comparisonOK)")
      let hardwareOK: Bool = {
        guard let air, let nearest, let m6 = c.models.first(where: { $0.ids.contains("Mac18,1") }),
          let pro = c.models.first(where: { $0.ids.contains("Mac17,7") }),
          let max32 = pro.configurations?.first(where: { $0.name == "M5 Max" && $0.gpu == 32 }),
          let max40 = pro.configurations?.first(where: { $0.name == "M5 Max" && $0.gpu == 40 })
        else { return false }
        let m1 = NotebookHardware(
          model: air, selection: NotebookSelection(chipID: "M1 · 8 CPU / 7 GPU", memory: 16),
          machine: m)
        let m2 = NotebookHardware(
          model: nearest, selection: NotebookSelection(memory: 24), machine: m)
        let m6Small = NotebookHardware(
          model: m6, selection: NotebookSelection(memory: 16), machine: m)
        let m6Large = NotebookHardware(
          model: m6, selection: NotebookSelection(memory: 24), machine: m)
        let restricted = NotebookHardware(
          model: pro, selection: NotebookSelection(chipID: max32.id, memory: 128), machine: m)
        let upgraded = NotebookHardware(
          model: pro, selection: NotebookSelection(chipID: max40.id, memory: 128), machine: m)
        let consistent = c.models.allSatisfy { model in
          guard let configs = model.configurations, !configs.isEmpty else { return false }
          return Set(configs.map(\.id)).count == configs.count
            && configs.allSatisfy { chip in
              !chip.memory.isEmpty
                && chip.memory.allSatisfy { (chip.bandwidth[String($0)] ?? 0) > 0 }
            }
        }
        print(
          "M1 RAM=\(m1.memory ?? 0)/\(m1.bandwidth ?? 0) M2 RAM=\(m2.memory ?? 0)/\(m2.bandwidth ?? 0) M6 bandwidth=\(m6Small.bandwidth ?? 0)/\(m6Large.bandwidth ?? 0) M5 Max RAM=\(restricted.memory ?? 0)/\(upgraded.memory ?? 0)"
        )
        return consistent && m1.memory == 16 && m1.bandwidth == 68.3 && m1.chip?.metal != nil
          && m2.memory == 24 && m2.bandwidth == 100 && m6Small.bandwidth == 153
          && m6Large.bandwidth == 170 && restricted.memory == 36 && upgraded.memory == 128
      }()
      print("Notebook configurations verified=\(hardwareOK)")
      let metricsOK =
        MetricComparison(18, 16)?.leader == .left
        && MetricComparison(150, 200)?.leader == .right
        && MetricComparison(16, 16) == nil
        && MetricComparison(nil, 200) == nil
        && MetricComparison(0, 16)?.leader == .right
      print("Metric highlighting verified=\(metricsOK)")
      exit(
        c.models.isEmpty || m1?.multi == nil || mobile?.name != "AMD Radeon 680M" || !searchOK
          || !comparisonOK || !hardwareOK || !metricsOK ? 1 : 0)
    }
  }
  var body: some Scene {
    Window("MMM", id: "main") { MainView() }.defaultSize(width: 1020, height: 735)
  }
}

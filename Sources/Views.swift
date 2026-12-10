import AppKit
import SwiftUI
import UniformTypeIdentifiers

typealias ViewState<Value> = SwiftUI.State<Value>

let green = Color(
  nsColor: NSColor(name: nil) { appearance in
    appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
      ? NSColor(srgbRed: 0.90, green: 0.72, blue: 0.52, alpha: 1)
      : NSColor(srgbRed: 0.49, green: 0.25, blue: 0.13, alpha: 1)
  })
struct LargeAction: ButtonStyle {
  @Environment(\.isEnabled) var enabled
  func makeBody(configuration: Configuration) -> some View {
    configuration.label.font(.body.weight(.semibold)).padding(.horizontal, 17)
      .frame(minHeight: 44).background(
        green.opacity(configuration.isPressed ? 0.24 : 0.12),
        in: RoundedRectangle(cornerRadius: 12)
      ).foregroundStyle(green)
      .contentShape(Rectangle()).opacity(enabled ? 1 : 0.45)
  }
}
struct BackButton: View {
  let title: String
  let action: () -> Void
  var body: some View {
    Button(action: action) { Label(title, systemImage: "arrow.left") }
      .buttonStyle(LargeAction()).keyboardShortcut("[", modifiers: .command)
  }
}
struct Panel<Content: View>: View {
  @ViewBuilder var content: Content
  var body: some View {
    content.padding(22).frame(maxWidth: .infinity, alignment: .leading)
      .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 22))
  }
}
struct ChipArt: View {
  let name: String
  var body: some View {
    ZStack {
      RoundedRectangle(cornerRadius: 20).fill(
        LinearGradient(
          colors: [
            Color(red: 0.38, green: 0.26, blue: 0.19), Color(red: 0.15, green: 0.11, blue: 0.09),
          ], startPoint: .topLeading,
          endPoint: .bottomTrailing))
      Text(name.split(separator: " ").first.map(String.init) ?? "M").font(
        .system(size: 32, weight: .semibold, design: .rounded)
      ).foregroundStyle(.white)
    }.frame(width: 106, height: 106)
  }
}
struct DataRow: View {
  var k: String, v: String
  var body: some View {
    HStack(alignment: .firstTextBaseline) {
      Text(k).foregroundStyle(.secondary)
      Spacer(minLength: 12)
      Text(v).multilineTextAlignment(.trailing).textSelection(.enabled)
    }.padding(.vertical, 3)
  }
}
struct SectionTitle: View {
  let title: String
  var body: some View { Text(title).font(.system(size: 19, weight: .semibold)).padding(.top, 5) }
}
let componentFields: [(String, String, [String])] = [
  ("Память", "memorychip", ["Память"]), ("SSD", "internaldrive", ["SSD"]),
  (
    "Дисплей", "display",
    [
      "Панель", "Диагональ", "Разрешение", "Плотность", "Яркость", "Цвет", "Контрастность",
      "ProMotion", "Фиксированные частоты",
    ]
  ), ("Аккумулятор", "battery.75percent", ["Батарея"]),
  ("Корпус", "ruler", ["Высота", "Ширина", "Глубина", "Масса"]), ("Охлаждение", "fan", []),
  ("Динамики", "hifispeaker.2", ["Динамики"]), ("Микрофон", "mic", ["Микрофон"]),
  ("Камера", "video", ["Камера"]),
]
struct Facts: View {
  let spec: ModelSpec, section: String
  var body: some View {
    let keys = componentFields.first { $0.0 == section }?.2 ?? []
    VStack(alignment: .leading, spacing: 6) {
      ForEach(keys, id: \.self) { key in
        if let value = spec.fields[key] { DataRow(k: key, v: value) }
      }
      if section == "Охлаждение" {
        DataRow(k: "Конструкция", v: spec.name.contains("Air") ? "Пассивная" : "С вентиляторами")
      }
      if section == "Корпус", let w = cm("Ширина"), let d = cm("Глубина") {
        DataRow(k: "Диагональ корпуса¹", v: unit(hypot(w, d), "cm", 1))
        Text("¹ Рассчитана по ширине и глубине основания.").font(.caption).foregroundStyle(
          .secondary)
      }
      Link("Спецификация Apple ↗", destination: URL(string: spec.url)!).font(.caption)
    }
  }
  func cm(_ key: String) -> Double? {
    guard let v = spec.fields[key], let n = Double(v.components(separatedBy: " ").first ?? "")
    else { return nil }
    return v.contains("cm") ? n : v.contains("inch") ? n * 2.54 : nil
  }
}
struct BenchBars: View {
  let title: String, peers: [Peer], selected: String
  var baseline: Peer? = nil
  var body: some View {
    VStack(alignment: .leading, spacing: 10) {
      Text(title).font(.headline)
      let rows =
        peers
        + [baseline].compactMap { $0 }.filter { own in
          !peers.contains { $0.id == own.id }
        }
      let high = rows.map(\.score).max() ?? 1
      if baseline == nil {
        Text("Для вашего Mac нет результата в этом тесте").font(.caption).foregroundStyle(
          .secondary)
      }
      ForEach(rows) { p in
        VStack(alignment: .leading, spacing: 4) {
          HStack {
            Text(p.name).font(.callout)
            if baseline?.id == p.id { Text("Ваш Mac").font(.caption).foregroundStyle(green) }
            Spacer()
            Text(p.score.formatted()).monospacedDigit().foregroundStyle(.secondary)
            if let baseline, baseline.score > 0 {
              Text(
                (Double(p.score) / Double(baseline.score)).formatted(
                  .percent.precision(.fractionLength(0...1)))
              )
              .font(.body.monospacedDigit().weight(.semibold)).frame(
                minWidth: 68, alignment: .trailing)
            }
          }
          GeometryReader { g in
            Capsule().fill(
              p.id == baseline?.id ? green : Color.secondary.opacity(p.name == selected ? 0.7 : 0.4)
            ).frame(
              width: g.size.width * Double(p.score) / Double(high))
          }.frame(height: 6)
        }
      }
    }
  }
}
struct ChipDetails: View {
  let chip: Chip
  let machine: Machine
  @ViewState var comparison: Chip?
  @ViewState var showSelector = false
  let catalog = Catalog.shared
  func near(_ a: [Peer], _ s: Int) -> Peer? { a.min { abs($0.score - s) < abs($1.score - s) } }
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Panel {
        HStack(spacing: 22) {
          ChipArt(name: chip.name)
          VStack(alignment: .leading, spacing: 7) {
            Text("Apple " + chip.name).font(.largeTitle.bold())
            Text("\(chip.cpu) ядер CPU   ·   \(chip.gpu) ядер GPU")
            if let ghz = chip.ghz {
              Text("Частота в отчёте Geekbench · " + unit(ghz, "GHz", 1)).foregroundStyle(
                .secondary)
            }
          }
        }
      }
      if let source = chip.url, let u = URL(string: source) {
        Link("Конфигурация iPad · Apple ↗", destination: u)
      }
      Panel {
        VStack(alignment: .leading, spacing: 14) {
          Text("Сравнение чипов").font(.title2.bold())
          Button {
            showSelector = true
          } label: {
            Label(
              comparison?.id ?? "Выбрать чип для сравнения", systemImage: "arrow.left.arrow.right")
          }.buttonStyle(LargeAction()).sheet(isPresented: $showSelector) {
            ChipSelector(current: chip, selection: $comparison)
          }
          let chosen = comparison
          if let chosen {
            DataRow(k: "Ядра CPU · \(chip.name) / \(chosen.name)", v: "\(chip.cpu) / \(chosen.cpu)")
            DataRow(k: "Ядра GPU", v: "\(chip.gpu) / \(chosen.gpu)")
          }
          cpuChart(
            title: "Single-Core", score: chip.score, selected: chosen, key: \.score,
            peers: catalog.cpuPeers)
          cpuChart(
            title: "Multi-Core", score: chip.multi, selected: chosen, key: \.multi,
            peers: catalog.multiPeers)
          if let device = chip.device, chip.score != nil {
            Text("Источник результатов CPU · \(device)").font(.caption).foregroundStyle(.secondary)
          }

          if let a = catalog.gpuPeers.first(where: { $0.name == "Apple " + chip.name }) {
            let others = catalog.gpuPeers.filter { $0.name.hasPrefix("Apple") && $0.name != a.name }
            let b =
              chosen.flatMap { c in others.first { $0.name == "Apple " + c.name } }
              ?? (chosen == nil ? near(others, a.score) : nil)
            BenchBars(
              title: "GPU · Geekbench 7 OpenCL",
              peers: [a, b, near(catalog.mobileGPU, a.score)]
                .compactMap { $0 }, selected: a.name,
              baseline: catalog.gpuPeers.first { $0.name == machine.chip })
            Text(
              "Оценка GPU объединяет конфигурации семейства. Мобильный аналог подобран по баллу OpenCL. Игровой FPS измеряется отдельно."
            ).font(.caption).foregroundStyle(.secondary)
          }
          HStack {
            Link(
              "Geekbench · Mac ↗",
              destination: URL(string: "https://browser.geekbench.com/mac-benchmarks")!)
            Link(
              "x86 ↗",
              destination: URL(string: "https://browser.geekbench.com/processor-benchmarks")!)
            Link(
              "GPU ↗", destination: URL(string: "https://browser.geekbench.com/opencl-benchmarks")!)
          }.font(.caption)
        }
      }
    }
  }
  @ViewBuilder func cpuChart(
    title: String, score: Int?, selected: Chip?, key: KeyPath<Chip, Int?>, peers: [Peer]
  ) -> some View {
    if let score {
      let candidates = catalog.chips.compactMap { c -> Peer? in
        guard c.name != chip.name, let value = c[keyPath: key] else { return nil }
        return Peer(name: c.id, score: value)
      }
      let apple = selected.flatMap { c in c[keyPath: key].map { Peer(name: c.id, score: $0) } }
      BenchBars(
        title: "CPU · Geekbench 7 " + title,
        peers: [
          Peer(name: chip.id, score: score), selected == nil ? near(candidates, score) : apple,
          near(peers, score),
        ].compactMap { $0 }, selected: chip.id,
        baseline: machine.config.flatMap { own in
          own[keyPath: key].map { Peer(name: own.id, score: $0) }
        })
      if selected != nil && apple == nil {
        Text("Для выбранного чипа нет результата " + title).font(.caption).foregroundStyle(
          .secondary)
      }
    } else {
      Text("Для этой конфигурации нет результата " + title).font(.caption).foregroundStyle(
        .secondary)
    }
  }

}
struct Guide: View {
  @ObservedObject var state: StateModel
  @ViewState var query = ""
  @ViewState var section = "Чипы"
  @ViewState var selected: Chip?
  @ViewState var model: ModelSpec?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      if let c = selected {
        BackButton(title: "К каталогу") { selected = nil }
        ChipDetails(chip: c, machine: state.mac).id(c.id)
      } else if let m = model {
        BackButton(title: "К каталогу") { model = nil }
        Panel {
          VStack(alignment: .leading, spacing: 15) {
            Text(m.name).font(.title2.bold())
            Facts(spec: m, section: section)
            ModelComparison(model: m, section: section)
          }
        }
      } else {
        HStack {
          Image(systemName: "magnifyingglass")
          TextField("Поиск по названию, конфигурации и характеристикам", text: $query)
            .textFieldStyle(.plain)
          if !query.isEmpty { Button("Очистить") { query = "" }.buttonStyle(.plain) }
        }.padding(11).background(.quaternary, in: RoundedRectangle(cornerRadius: 9))
        Picker("Компонент", selection: $section) {
          ForEach(["Чипы"] + componentFields.map { $0.0 }, id: \.self) { Text($0) }
        }.frame(maxWidth: 330)
        if section == "Чипы" {
          let rows = Catalog.shared.chips.filter { matches(chipSearchText($0)) }
            .sorted { a, b in a == state.mac.config && b != state.mac.config }
          Text("Конфигурации M-серии · \(rows.count)").font(.headline)
          ForEach(rows) { c in
            Button {
              selected = c
            } label: {
              HStack {
                Image(systemName: "cpu").foregroundStyle(green)
                Text(c.id)
                if c.device == "iPad" { Text("iPad").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if c == state.mac.config { Text("Этот Mac").foregroundStyle(green) }
                Image(systemName: "chevron.right")
              }.padding(12).background(
                .quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 9))
            }.buttonStyle(.plain)
          }
          if rows.isEmpty { Text("Совпадений нет").foregroundStyle(.secondary) }
        } else {
          let keys = componentFields.first { $0.0 == section }?.2 ?? []
          let rows = Catalog.shared.models.filter { m in
            matches(
              ([m.name, m.id, section] + keys.compactMap { m.fields[$0] }).joined(separator: " "))
          }.sorted { a, b in a.ids.contains(state.mac.model) && !b.ids.contains(state.mac.model) }
          ForEach(rows) { m in
            Button {
              model = m
            } label: {
              Panel {
                HStack {
                  VStack(alignment: .leading, spacing: 4) {
                    Text(m.name).font(.headline)
                    Text(m.id + "  ·  " + (keys.compactMap { m.fields[$0] }.first ?? section)).font(
                      .caption
                    ).foregroundStyle(.secondary)
                  }
                  Spacer()
                  if m.ids.contains(state.mac.model) { Text("Этот Mac").foregroundStyle(green) }
                  Image(systemName: "chevron.right")
                }
              }
            }.buttonStyle(.plain)
          }
          if rows.isEmpty { Text("Совпадений нет").foregroundStyle(.secondary) }
        }
      }
    }
  }
  func matches(_ s: String) -> Bool {
    searchMatches(query, in: s)
  }
}

struct ModelComparison: View {
  let model: ModelSpec, section: String
  @ViewState var other = ""
  @ViewState var choosing = false
  var body: some View {
    Button {
      choosing = true
    } label: {
      Label(
        Catalog.shared.models.first { $0.id == other }?.name ?? "Сравнить с другим MacBook",
        systemImage: "arrow.left.arrow.right")
    }.sheet(isPresented: $choosing) {
      MacPicker(title: "Сравнить " + section.lowercased(), excluding: model.id, current: nil) {
        other = $0.id
      }
    }
    if let b = Catalog.shared.models.first(where: { $0.id == other }) {
      let keys = componentFields.first { $0.0 == section }?.2 ?? []
      if section == "Охлаждение" {
        ForEach([model, b]) { Mac in
          DataRow(k: Mac.name, v: Mac.cooling)
        }
      }
      ForEach(keys, id: \.self) { key in
        let a = model.fields[key]
        let v = b.fields[key]
        if a != nil || v != nil {
          VStack(alignment: .leading, spacing: 4) {
            Text(key).font(.headline)
            ForEach([model, b]) { m in
              let raw = m.fields[key] ?? "—"
              DataRow(k: m.name + " · " + m.ids[0], v: raw)
              if let value = Self.scalar(raw, key),
                let comparison = MetricComparison(
                  Self.scalar(a ?? "", key), Self.scalar(v ?? "", key))
              {
                let left = m.id == model.id
                let highlighted =
                  key == "Масса"
                  ? left != (comparison.leader == .left)
                  : left == (comparison.leader == .left)
                GeometryReader { g in
                  Capsule().fill(highlighted ? green : Color.secondary.opacity(0.45)).frame(
                    width: g.size.width * value / comparison.maximum)
                }.frame(height: 5).accessibilityHidden(true)
              }
            }
          }
        }
      }
      Link("Спецификация второй модели ↗", destination: URL(string: b.url)!)
    }
  }
  static func scalar(_ raw: String, _ key: String) -> Double? {
    guard
      ["Диагональ", "Плотность", "Глубина", "Ширина", "Батарея", "Высота", "Масса"].contains(key),
      !raw.contains("/"), !raw.contains("-"), !raw.contains("–"), !raw.contains("inch"),
      !raw.contains("pounds")
    else { return nil }
    return Double(raw.prefix { $0.isNumber || $0 == "." })
  }
}

func searchMatches(_ query: String, in value: String) -> Bool {
  func normalize(_ input: String) -> String {
    var text = input.folding(
      options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil)
    // Long aliases precede their shorter variants.
    for (alias, canonical) in [
      ("оперативная память", "ram"), ("оперативная", "ram"), ("память", "ram"),
      ("макбукпро", "macbookpro"), ("макбук", "macbook"), ("мак бук", "macbook"),
      ("эппл", "apple"), ("эпл", "apple"), ("эйр", "air"), ("аир", "air"),
      ("ультра", "ultra"), ("макс", "max"), ("ядра", "core"),
      ("ядер", "core"), ("гэбэ", "gb"), ("гб", "gb"), ("тб", "tb"), ("герц", "hz"),
      ("процессор", "cpu"), ("видеочип", "gpu"), ("графика", "gpu"), ("цпу", "cpu"), ("гпу", "gpu"),
      ("про", "pro"), ("озу", "ram"), ("ссд", "ssd"), ("м", "m"),
    ] {
      text = text.replacingOccurrences(
        of: alias.folding(
          options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: nil),
        with: canonical)
    }
    return text.filter { $0.isLetter || $0.isNumber }
  }
  let target = normalize(value)
  let whole = normalize(query)
  if whole.isEmpty || target.contains(whole) { return true }
  return query.split(whereSeparator: \.isWhitespace).allSatisfy {
    target.contains(normalize(String($0)))
  }
}

struct ChipSelector: View {
  let current: Chip
  @Binding var selection: Chip?
  @Environment(\.dismiss) var dismiss
  @ViewState private var query = ""
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text("Сравнить с другим чипом").font(.title2.bold())
        Spacer()
        Button("Готово") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      HStack {
        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
        TextField("Название, поколение или число ядер", text: $query).textFieldStyle(.plain)
      }.padding(14).background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
      if selection != nil {
        Button("Подбирать автоматически") {
          selection = nil
          dismiss()
        }
      }
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 172), spacing: 10)], spacing: 10) {
          ForEach(
            Catalog.shared.chips.filter {
              $0.id != current.id && searchMatches(query, in: chipSearchText($0))
            }
          ) { c in
            Button {
              selection = c
              dismiss()
            } label: {
              VStack(alignment: .leading, spacing: 6) {
                Label(c.name, systemImage: "cpu").font(.headline)
                Text("\(c.cpu) CPU · \(c.gpu) GPU").font(.caption).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, alignment: .leading).padding(14)
                .background(
                  green.opacity(selection?.id == c.id ? 0.2 : 0.07),
                  in: RoundedRectangle(cornerRadius: 14)
                )
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }
    }.padding(24).frame(width: 650, height: 530).buttonStyle(LargeAction())
  }
}

func chipSearchText(_ chip: Chip) -> String {
  "\(chip.id) Apple \(chip.device ?? "") \(chip.cpu)-core CPU \(chip.gpu)-core GPU CPU \(chip.cpu) GPU \(chip.gpu)"
}

import SwiftUI

extension ModelSpec {
  var isAir: Bool { name.hasPrefix("MacBook Air") }
  var cooling: String { isAir ? "Пассивное" : "Активное (вентиляторы)" }
  var generation: Int { fields["Чипы"]?.dropFirst().first?.wholeNumberValue ?? 0 }

  func nearest(in models: [ModelSpec]) -> ModelSpec? {
    let diagonal = ModelComparison.scalar(fields["Диагональ"] ?? "", "Диагональ")
    let year = Int(fields["Год"] ?? "") ?? 0
    func distance(_ candidate: ModelSpec) -> (Int, Double, Int, Int, String) {
      let size = ModelComparison.scalar(candidate.fields["Диагональ"] ?? "", "Диагональ")
      let candidateYear = Int(candidate.fields["Год"] ?? "") ?? 0
      return (
        isAir == candidate.isAir ? 0 : 1,
        abs((diagonal ?? 0) - (size ?? 0)),
        abs(generation - candidate.generation),
        abs(year - candidateYear),
        candidate.id
      )
    }
    return models.filter { $0.id != id }.min { distance($0) < distance($1) }
  }
}

struct MacPicker: View {
  let title: String, excluding: String?, current: String?
  let select: (ModelSpec) -> Void
  @Environment(\.dismiss) var dismiss
  @ViewState var query = ""
  @ViewState var family = "Все"
  var body: some View {
    let filtered = Catalog.shared.models.filter { m in
      m.id != excluding
        && (family == "Все" || (family == "Air") == m.isAir)
        && searchMatches(
          query, in: ([m.name, m.id] + m.fields.values.sorted()).joined(separator: " "))
    }
    VStack(alignment: .leading, spacing: 16) {
      HStack {
        Text(title).font(.title2.bold()).lineLimit(2)
        Spacer()
        Button("Закрыть") { dismiss() }.keyboardShortcut(.cancelAction)
      }
      HStack {
        Image(systemName: "magnifyingglass")
        TextField("Модель, чип или год", text: $query).textFieldStyle(.plain)
      }.padding(14).background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12))
      HStack {
        ForEach(["Все", "Air", "Pro"], id: \.self) { group in
          Button(group) { family = group }.background(
            green.opacity(family == group ? 0.16 : 0), in: RoundedRectangle(cornerRadius: 12)
          )
          .accessibilityAddTraits(family == group ? .isSelected : [])
        }
      }
      if filtered.isEmpty { Text("Модели не найдены").foregroundStyle(.secondary) }
      ScrollView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 250), spacing: 12)], spacing: 12) {
          ForEach(filtered) { m in
            Button {
              select(m)
              dismiss()
            } label: {
              VStack(alignment: .leading, spacing: 7) {
                Image(systemName: m.isAir ? "laptopcomputer" : "laptopcomputer.and.arrow.down")
                  .foregroundStyle(green)
                Text(m.name).font(.headline).fixedSize(horizontal: false, vertical: true)
                Text(
                  [m.fields["Чипы"], m.fields["Диагональ"], m.fields["Год"]].compactMap { $0 }
                    .joined(separator: " · ")
                )
                .font(.caption).foregroundStyle(.secondary)
                Text(current.map { m.ids.contains($0) } == true ? "Ваш Mac · " + m.id : m.id)
                  .font(.caption2).foregroundStyle(.secondary)
              }.frame(maxWidth: .infinity, minHeight: 106, alignment: .leading).padding(14)
                .background(green.opacity(0.08), in: RoundedRectangle(cornerRadius: 15))
                .contentShape(Rectangle())
            }.buttonStyle(.plain)
          }
        }
      }
    }.padding(24).frame(width: 650, height: 570).buttonStyle(LargeAction())
  }
}

struct ComparisonFact: Identifiable {
  let id: String
  let left: String?
  let right: String?
}

struct NotebookComparison: View {
  @ObservedObject var state: StateModel
  @ViewState var firstID: String?
  @ViewState var secondID: String?
  @ViewState var selecting: Int?
  @ViewState private var leftOptions = NotebookSelection()
  @ViewState private var rightOptions = NotebookSelection()
  private let models = Catalog.shared.models
  var body: some View {
    let first = models.first { $0.id == firstID } ?? state.mac.spec
    let second = models.first { $0.id == secondID } ?? first?.nearest(in: models)
    VStack(alignment: .leading, spacing: 17) {
      HStack(alignment: .top, spacing: 12) {
        modelCard(first, side: 1, options: $leftOptions)
        modelCard(second, side: 2, options: $rightOptions)
      }
      if firstID == nil && secondID == nil && first != nil {
        Text(
          "По умолчанию — ваш Mac и ближайшая модель по линейке, диагонали, поколению чипа и году."
        ).font(.caption).foregroundStyle(.secondary)
      }
      if let first, let second {
        NotebookPerformance(
          left: NotebookHardware(model: first, selection: leftOptions, machine: state.mac),
          right: NotebookHardware(model: second, selection: rightOptions, machine: state.mac))
        summaries(first, second)
        ForEach(sections, id: \.0) { section in
          Panel {
            VStack(alignment: .leading, spacing: 12) {
              SectionTitle(title: section.0)
              ForEach(facts(section.1, first: first, second: second)) { fact in
                VStack(alignment: .leading, spacing: 5) {
                  Text(fact.id).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                  HStack(alignment: .top, spacing: 12) {
                    Text(fact.left ?? missing).frame(maxWidth: .infinity, alignment: .leading)
                    Text(fact.right ?? missing).frame(maxWidth: .infinity, alignment: .leading)
                  }.textSelection(.enabled)
                }
              }
            }
          }
        }
        if state.mac.spec?.id == first.id || state.mac.spec?.id == second.id {
          Panel {
            VStack(alignment: .leading) {
              SectionTitle(title: "Комплектация вашего Mac")
              DataRow(k: "Чип", v: state.mac.chip)
              DataRow(
                k: "Ядра CPU / GPU",
                v: "\(state.mac.cpu) / " + (state.mac.gpu.map(String.init) ?? "—"))
              DataRow(k: "Установленная память", v: gib(state.mac.ram))
              DataRow(k: "Физический SSD", v: unit(state.mac.capacity.map { $0 / 1e9 }, "GB", 1))
            }
          }
        }
      }
    }.sheet(isPresented: Binding(get: { selecting != nil }, set: { if !$0 { selecting = nil } })) {
      MacPicker(
        title: selecting == 1 ? "Первый MacBook" : "Второй MacBook",
        excluding: selecting == 1 ? second?.id : first?.id, current: state.mac.model
      ) { m in
        if selecting == 1 {
          if secondID == nil { secondID = second?.id }
          if firstID != m.id { leftOptions = NotebookSelection() }
          firstID = m.id
        } else {
          if secondID != m.id { rightOptions = NotebookSelection() }
          secondID = m.id
        }
      }
    }
  }

  private let sections: [(String, [String])] = [
    ("Чип и конфигурации", ["Год", "Чипы", "Память", "SSD"]),
    (
      "Дисплей",
      [
        "Панель", "Диагональ", "Разрешение", "Плотность", "Яркость", "Цвет", "Контрастность",
        "ProMotion", "Фиксированные частоты",
      ]
    ),
    ("Корпус и охлаждение", ["Высота", "Ширина", "Глубина", "Масса", "Охлаждение"]),
    ("Аккумулятор", ["Батарея", "Интернет по Wi-Fi (Apple)", "Видео (Apple)"]),
    ("Камера, звук и разъёмы", ["Камера", "Динамики", "Микрофон", "Разъёмы (по Apple)"]),
  ]
  private func facts(_ keys: [String], first: ModelSpec, second: ModelSpec) -> [ComparisonFact] {
    keys.map { key in
      ComparisonFact(
        id: key,
        left: key == "Охлаждение" ? first.cooling : first.fields[key],
        right: key == "Охлаждение" ? second.cooling : second.fields[key])
    }
  }
  private func modelCard(_ model: ModelSpec?, side: Int, options: Binding<NotebookSelection>)
    -> some View
  {
    Panel {
      VStack(alignment: .leading, spacing: 10) {
        Text(model?.name ?? "Выберите MacBook").font(.headline)
          .frame(minHeight: 44, alignment: .topLeading)
        if let model, let url = URL(string: model.url) {
          Text(model.id + (model.ids.contains(state.mac.model) ? " · Ваш Mac" : "")).font(.caption)
            .foregroundStyle(.secondary)
          Link("Спецификация Apple ↗", destination: url).buttonStyle(.plain).font(.caption)
        }
        if let model {
          NotebookConfigurationControl(model: model, machine: state.mac, selection: options)
        }
        Button {
          selecting = side
        } label: {
          Label("Выбрать модель", systemImage: "magnifyingglass")
        }
      }
    }
  }

  private func summaries(_ first: ModelSpec, _ second: ModelSpec) -> some View {
    Panel {
      VStack(alignment: .leading, spacing: 12) {
        SectionTitle(title: "Плюсы и компромиссы")
        HStack(alignment: .top, spacing: 12) {
          assessment(first, versus: second)
          assessment(second, versus: first)
        }
        Text(
          "Сводка строится по спецификациям обеих моделей. RAM и SSD в таблице — заводские варианты. Время работы указано по методике Apple."
        ).font(.caption).foregroundStyle(.secondary)
      }
    }
  }
  private func assessment(_ model: ModelSpec, versus other: ModelSpec) -> some View {
    let results = tradeoffs(model, other)
    return VStack(alignment: .leading, spacing: 6) {
      Text(model.fields["Чипы"] ?? model.name).font(.headline)
      if results.isEmpty {
        Text("По сопоставимым параметрам отличий для сводки нет.").foregroundStyle(.secondary)
      }
      ForEach(results, id: \.1) { result in
        Label(result.1, systemImage: result.0).font(.callout)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }
  private func tradeoffs(_ a: ModelSpec, _ b: ModelSpec) -> [(String, String)] {
    var notes: [(String, String)] = []
    for (key, greater, lesser, preferGreater) in [
      ("Масса", "Тяжелее", "Легче", false),
      ("Батарея", "Больше номинальная ёмкость батареи", "Меньше номинальная ёмкость батареи", true),
      ("Диагональ", "Больше экран", "Меньше экран", true),
      ("Ширина", "Шире корпус", "Уже корпус", false),
    ] {
      guard let x = ModelComparison.scalar(a.fields[key] ?? "", key),
        let y = ModelComparison.scalar(b.fields[key] ?? "", key), x != y
      else { continue }
      notes.append(
        ((x > y) == preferGreater ? "plus.circle" : "minus.circle", x > y ? greater : lesser))
    }
    for (key, more, less) in [
      ("Память", "Выше максимальный объём RAM", "Ниже максимальный объём RAM"),
      ("SSD", "Выше максимальный объём SSD", "Ниже максимальный объём SSD"),
    ] {
      if let x = maxCapacity(a.fields[key]), let y = maxCapacity(b.fields[key]), x != y {
        notes.append(x > y ? ("plus.circle", more) : ("minus.circle", less))
      }
    }
    if a.isAir != b.isAir {
      notes.append(
        a.isAir
          ? ("plus.circle", "Бесшумное охлаждение без вентилятора")
          : ("plus.circle", "Активное охлаждение для длительной нагрузки"))
      notes.append(
        a.isAir
          ? ("minus.circle", "Пассивный отвод тепла при длительной нагрузке")
          : ("minus.circle", "Вентиляторы могут быть слышны под нагрузкой"))
    }
    if let x = a.fields["ProMotion"], !x.isEmpty, b.isAir {
      notes.append(("plus.circle", "Адаптивная частота экрана " + x))
    }
    if let x = b.fields["ProMotion"], !x.isEmpty, a.isAir {
      notes.append(("minus.circle", "Дисплей без ProMotion"))
    }
    return notes
  }
  private func maxCapacity(_ raw: String?) -> Double? {
    raw?.components(separatedBy: "/").compactMap { option -> Double? in
      let pieces = option.split(whereSeparator: \.isWhitespace)
      guard pieces.count == 2, let amount = Double(pieces[0]) else { return nil }
      switch pieces[1] {
      case "TB": return amount * 1000
      case "GB": return amount
      default: return nil
      }
    }.max()
  }

}

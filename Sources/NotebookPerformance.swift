import SwiftUI

struct NotebookChip: Codable, Identifiable {
  let name: String
  let cpu: Int
  let gpu: Int
  let memory: [Int]
  let bandwidth: [String: Double]
  let single: Int?
  let multi: Int?
  let metal: Int?
  let ghz: Double?
  let benchmarkDevice: String?
  var id: String { "\(name) · \(cpu) CPU / \(gpu) GPU" }
}

struct NotebookSelection {
  var chipID: String?
  var memory: Int?
}

struct NotebookHardware {
  let model: ModelSpec
  let chip: NotebookChip?
  let memory: Int?
  let single: Int?
  let multi: Int?
  let ghz: Double?
  let benchmarkDevice: String?
  var bandwidth: Double? { memory.flatMap { chip?.bandwidth[String($0)] } }
  var openCL: Peer? { Catalog.shared.gpuPeers.first { $0.name == "Apple " + (chip?.name ?? "") } }

  init(model: ModelSpec, selection: NotebookSelection, machine: Machine) {
    self.model = model
    let isLocalModel = model.ids.contains(machine.model)
    let options = model.configurations ?? []
    let actualChip =
      isLocalModel
      ? options.first {
        "Apple " + $0.name == machine.chip && $0.cpu == machine.cpu && $0.gpu == machine.gpu
      } : nil
    let selected = options.first { $0.id == selection.chipID } ?? actualChip ?? options.first
    chip = selected
    let installed = Int((machine.ram / 1_073_741_824).rounded())
    let actualMemory = actualChip?.id == selected?.id && isLocalModel ? installed : nil
    let available = selected?.memory ?? []
    memory =
      [selection.memory, actualMemory].compactMap { $0 }.first { available.contains($0) }
      ?? available.first
    // The fallback is a reference for the selected chip, with the benchmark host shown in the UI.
    let fallback = Catalog.shared.chips.first { $0.id == selected?.id && $0.score != nil }
    single = selected?.single ?? fallback?.score
    multi = selected?.multi ?? fallback?.multi
    ghz = selected?.ghz ?? fallback?.ghz
    benchmarkDevice = selected?.benchmarkDevice ?? fallback?.device
  }
}

struct NotebookConfigurationControl: View {
  let model: ModelSpec
  let machine: Machine
  @Binding var selection: NotebookSelection

  var body: some View {
    let config = NotebookHardware(model: model, selection: selection, machine: machine)
    if let chip = config.chip {
      if let choices = model.configurations, choices.count > 1 {
        Menu {
          ForEach(choices) { option in
            Button {
              if selection.memory == nil && option.memory.contains(config.memory ?? 0) {
                selection.memory = config.memory
              } else if let memory = selection.memory, !option.memory.contains(memory) {
                selection.memory = nil
              }
              selection.chipID = option.id
            } label: {
              if option.id == chip.id {
                Label(option.id, systemImage: "checkmark")
              } else {
                Text(option.id)
              }
            }
          }
        } label: {
          Label(chip.id, systemImage: "cpu")
        }.controlSize(.large)
      } else {
        Label(chip.id, systemImage: "cpu").font(.callout)
      }
      Text("Объединённая память").font(.caption).foregroundStyle(.secondary)
      LazyVGrid(
        columns: [GridItem(.adaptive(minimum: 65), spacing: 5)], alignment: .leading, spacing: 5
      ) {
        ForEach(chip.memory, id: \.self) { size in
          Button {
            selection.memory = size
          } label: {
            Text("\(size) GB").font(.callout.weight(.medium)).padding(.vertical, 7)
              .frame(maxWidth: .infinity)
              .background(
                green.opacity(size == config.memory ? 0.24 : 0.08),
                in: RoundedRectangle(cornerRadius: 8)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(size == config.memory ? .isSelected : [])
        }
      }
    }
  }
}

struct MetricComparison {
  enum Leader { case left, right }

  let left: Double
  let right: Double
  var leader: Leader { left > right ? .left : .right }
  var maximum: Double { max(left, right) }

  init?(_ left: Double?, _ right: Double?) {
    guard let left, let right, left.isFinite, right.isFinite,
      left >= 0, right >= 0, left != right
    else { return nil }
    self.left = left
    self.right = right
  }
}

struct NotebookPerformance: View {
  let left: NotebookHardware
  let right: NotebookHardware
  private let catalog = Catalog.shared

  var body: some View {
    VStack(alignment: .leading, spacing: 17) {
      Panel {
        VStack(alignment: .leading, spacing: 13) {
          SectionTitle(title: "Процессор")
          values(
            "Чип и ядра CPU", left.chip.map { "\($0.name) · \($0.cpu) ядер" },
            right.chip.map { "\($0.name) · \($0.cpu) ядер" })
          values("Частота в сводке Geekbench", frequency(left), frequency(right))
          scale(
            "Geekbench 7 · Single-Core", left.single.map(Double.init), right.single.map(Double.init)
          )
          scale(
            "Geekbench 7 · Multi-Core", left.multi.map(Double.init), right.multi.map(Double.init))
          values("Mac в сводке Geekbench", left.benchmarkDevice, right.benchmarkDevice)
          values(
            "Аналог x86 · Single-Core", cpuPeer(left.single, peers: catalog.cpuPeers),
            cpuPeer(right.single, peers: catalog.cpuPeers))
          values(
            "Аналог x86 · Multi-Core", cpuPeer(left.multi, peers: catalog.multiPeers),
            cpuPeer(right.multi, peers: catalog.multiPeers))
          Text(
            "Аналог подбирается отдельно для каждого теста. Сводка Geekbench может объединять результаты с разным объёмом RAM."
          )
          .font(.caption).foregroundStyle(.secondary)
          links([("Mac Benchmarks", "mac-benchmarks"), ("Процессоры x86", "processor-benchmarks")])
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 13) {
          SectionTitle(title: "Графика")
          values(
            "GPU", left.chip.map { "Apple \($0.name) · \($0.gpu) ядер" },
            right.chip.map { "Apple \($0.name) · \($0.gpu) ядер" })
          scale(
            "Geekbench 7 · Metal · конфигурация Mac",
            left.chip?.metal.map(Double.init), right.chip?.metal.map(Double.init))
          scale(
            "Geekbench 7 · OpenCL · семейство GPU",
            left.openCL.map { Double($0.score) }, right.openCL.map { Double($0.score) })
          values(
            "Мобильный аналог · OpenCL", gpuPeer(left, mobile: true), gpuPeer(right, mobile: true))
          values(
            "Близкий GPU Apple · OpenCL", gpuPeer(left, mobile: false),
            gpuPeer(right, mobile: false))
          Text(
            "OpenCL объединяет конфигурации одного семейства GPU. Metal и OpenCL имеют разные шкалы. Игровой FPS зависит от игры и её настроек."
          )
          .font(.caption).foregroundStyle(.secondary)
          links([("Mac Benchmarks", "mac-benchmarks"), ("OpenCL", "opencl-benchmarks")])
        }
      }
      Panel {
        VStack(alignment: .leading, spacing: 13) {
          SectionTitle(title: "Объединённая память")
          scale(
            "Выбранный объём", left.memory.map(Double.init), right.memory.map(Double.init),
            suffix: "GB")
          scale(
            "Пропускная способность по спецификации", left.bandwidth, right.bandwidth,
            suffix: "GB/s")
          values("Доступные объёмы для этого чипа", memoryOptions(left), memoryOptions(right))
          values("Похожая конфигурация памяти", memoryPeer(left), memoryPeer(right))
          Text(
            "Пропускная способность — пиковое значение для выбранной конфигурации. Сравнение памяти учитывает объём и пропускную способность. Задержка и фактическая скорость зависят от нагрузки."
          )
          .font(.caption).foregroundStyle(.secondary)
          if [left, right].contains(where: { $0.chip?.name == "M1" }) {
            Link(
              "Пропускная способность M1 · Notebookcheck ↗",
              destination: URL(
                string:
                  "https://www.notebookcheck.net/Apple-M1-7-Core-GPU-Benchmarks-and-Specs.504540.0.html"
              )!
            )
            .buttonStyle(.plain).foregroundStyle(green).font(.caption)
          }
        }
      }
    }
  }

  private func frequency(_ hardware: NotebookHardware) -> String? {
    hardware.ghz.map { $0.formatted(.number.precision(.fractionLength(1...2))) + " GHz" }
  }

  private func cpuPeer(_ score: Int?, peers: [Peer]) -> String? {
    score.flatMap { target in
      peers.min { abs($0.score - target) < abs($1.score - target) }.map { peer in
        let difference = Double(peer.score - target) / Double(target)
        let amount = difference.formatted(.percent.precision(.fractionLength(0...1)))
        return "\(peer.name) · \(peer.score.formatted()) (" + (difference > 0 ? "+" : "") + amount
          + ")"
      }
    }
  }

  private func gpuPeer(_ hardware: NotebookHardware, mobile: Bool) -> String? {
    guard let own = hardware.openCL else { return nil }
    let peers =
      mobile
      ? catalog.mobileGPU
      : catalog.gpuPeers.filter {
        $0.name.hasPrefix("Apple ") && $0.name != own.name
      }
    return cpuPeer(own.score, peers: peers)
  }

  private func memoryOptions(_ hardware: NotebookHardware) -> String? {
    hardware.chip?.memory.map { "\($0) GB" }.joined(separator: " / ")
  }

  private func memoryPeer(_ hardware: NotebookHardware) -> String? {
    guard let size = hardware.memory, let speed = hardware.bandwidth else { return nil }
    let alternatives = catalog.models.filter { $0.id != hardware.model.id }.flatMap { model in
      (model.configurations ?? []).compactMap { chip -> (ModelSpec, NotebookChip, Double)? in
        chip.bandwidth[String(size)].map { (model, chip, $0) }
      }
    }
    guard
      let match = alternatives.min(by: {
        (abs($0.2 - speed), abs($0.0.generation - hardware.model.generation), $0.0.id, $0.1.id)
          < (abs($1.2 - speed), abs($1.0.generation - hardware.model.generation), $1.0.id, $1.1.id)
      })
    else { return nil }
    return "\(match.0.name) · \(match.1.name) · \(size) GB / \(render(match.2, suffix: "GB/s"))"
  }

  private func values(_ title: String, _ a: String?, _ b: String?) -> some View {
    VStack(alignment: .leading, spacing: 5) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
      HStack(alignment: .top, spacing: 16) {
        Text(a ?? missing).frame(maxWidth: .infinity, alignment: .leading)
        Text(b ?? missing).frame(maxWidth: .infinity, alignment: .leading)
      }.textSelection(.enabled)
    }
  }

  private func scale(_ title: String, _ a: Double?, _ b: Double?, suffix: String = "") -> some View
  {
    let comparison = MetricComparison(a, b)
    return VStack(alignment: .leading, spacing: 6) {
      Text(title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
      HStack(spacing: 16) {
        bar(
          a, maximum: comparison?.maximum, suffix: suffix, highlighted: comparison?.leader == .left)
        bar(
          b, maximum: comparison?.maximum, suffix: suffix, highlighted: comparison?.leader == .right
        )
      }
      if let comparison, comparison.left > 0 {
        let change = (comparison.right - comparison.left) / comparison.left
        Text(
          "Справа " + (change > 0 ? "+" : "−")
            + abs(change).formatted(.percent.precision(.fractionLength(1)))
            + " относительно левой модели"
        ).font(.caption).foregroundStyle(.secondary)
      }
    }
  }

  private func bar(_ value: Double?, maximum: Double?, suffix: String, highlighted: Bool)
    -> some View
  {
    VStack(alignment: .leading, spacing: 5) {
      Text(value.map { render($0, suffix: suffix) } ?? missing).font(.body.monospacedDigit())
      if let value, let maximum {
        GeometryReader { proxy in
          Capsule().fill(Color.primary.opacity(0.07))
            .overlay(alignment: .leading) {
              Capsule().fill(highlighted ? green : Color.secondary)
                .frame(width: proxy.size.width * value / maximum)
            }
        }.frame(height: 5).accessibilityHidden(true)
      }
    }.frame(maxWidth: .infinity, alignment: .leading)
  }

  private func render(_ value: Double, suffix: String) -> String {
    value.formatted(.number.precision(.fractionLength(0...1)))
      + (suffix.isEmpty ? "" : " " + suffix)
  }

  private func links(_ entries: [(String, String)]) -> some View {
    HStack(spacing: 14) {
      ForEach(entries, id: \.1) { title, page in
        Link(title + " ↗", destination: URL(string: "https://browser.geekbench.com/" + page)!)
          .buttonStyle(.plain)
      }
    }.foregroundStyle(green).font(.caption)
  }
}

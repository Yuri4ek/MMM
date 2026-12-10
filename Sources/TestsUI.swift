import AVFoundation
import AppKit
import Carbon
import SwiftUI

final class MediaTest: ObservableObject {
  @Published var status = "Выберите проверку"
  @Published var level = 0.0
  @Published var active = false
  let capture = AVCaptureSession(), engine = AVAudioEngine()
  private var player: AVAudioPlayer?, tap = false, generation = 0
  func stop() {
    generation += 1
    if capture.isRunning { capture.stopRunning() }
    for i in capture.inputs { capture.removeInput(i) }
    if tap {
      engine.inputNode.removeTap(onBus: 0)
      tap = false
    }
    engine.stop()
    player?.stop()
    active = false
    level = 0
    status = "Проверка остановлена"
  }
  func start(_ type: AVMediaType) {
    stop()
    let token = generation
    status = "Запрос доступа…"
    AVCaptureDevice.requestAccess(for: type) { ok in
      DispatchQueue.main.async {
        guard token == self.generation else { return }
        guard ok else {
          self.status = "Разрешите доступ в настройках конфиденциальности macOS."
          return
        }
        do {
          if type == .video {
            guard let device = AVCaptureDevice.default(for: .video) else {
              self.status = "Камера не найдена"
              return
            }
            let input = try AVCaptureDeviceInput(device: device)
            guard self.capture.canAddInput(input) else {
              self.status = "Камера занята"
              return
            }
            self.capture.addInput(input)
            self.capture.startRunning()
            self.active = self.capture.isRunning
            self.status = self.active ? device.localizedName : "Нет видеопотока"
          } else {
            let node = self.engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
              self.status = "Микрофон не найден"
              return
            }
            node.installTap(onBus: 0, bufferSize: 2048, format: format) { buffer, _ in
              guard let ch = buffer.floatChannelData?[0], buffer.frameLength > 0 else { return }
              let n = Int(buffer.frameLength)
              let rms = sqrt(
                (0..<n).reduce(0.0) { $0 + Double(ch[$1]) * Double(ch[$1]) } / Double(n))
              DispatchQueue.main.async {
                if self.generation == token {
                  self.level = max(0, min(1, (20 * log10(max(0.000001, rms)) + 60) / 60))
                }
              }
            }
            self.tap = true
            try self.engine.start()
            self.active = true
            self.status = "Говорите в микрофон"
          }
        } catch {
          self.stop()
          self.status = error.localizedDescription
        }
      }
    }
  }
  func tone(_ right: Bool) {
    var pcm = Data()
    func append<T: FixedWidthInteger>(_ v: T, _ data: inout Data) {
      var n = v.littleEndian
      withUnsafeBytes(of: &n) { data.append(contentsOf: $0) }
    }
    let frames = 22050
    for i in 0..<frames {
      let env = min(1, Double(min(i, frames - i)) / 700)
      let v = Int16(sin(Double(i) * 2 * Double.pi * 440 / 44100) * 4200 * env)
      append(right ? Int16(0) : v, &pcm)
      append(right ? v : Int16(0), &pcm)
    }
    var wav = Data("RIFF".utf8)
    append(UInt32(36 + pcm.count), &wav)
    wav.append(Data("WAVEfmt ".utf8))
    append(UInt32(16), &wav)
    append(UInt16(1), &wav)
    append(UInt16(2), &wav)
    append(UInt32(44100), &wav)
    append(UInt32(176400), &wav)
    append(UInt16(4), &wav)
    append(UInt16(16), &wav)
    wav.append(Data("data".utf8))
    append(UInt32(pcm.count), &wav)
    wav.append(pcm)
    do {
      player = try AVAudioPlayer(data: wav)
      status =
        player?.play() == true ? (right ? "Правый канал" : "Левый канал") : "Вывод недоступен"
    } catch { status = error.localizedDescription }
  }
}
struct Preview: NSViewRepresentable {
  let session: AVCaptureSession
  final class Surface: NSView {
    let preview = AVCaptureVideoPreviewLayer()
    override func layout() {
      super.layout()
      preview.frame = bounds
    }
  }
  func makeNSView(context: Context) -> Surface {
    let v = Surface()
    v.wantsLayer = true
    v.preview.session = session
    v.preview.videoGravity = .resizeAspect
    v.layer?.addSublayer(v.preview)
    return v
  }
  func updateNSView(_ v: Surface, context: Context) {}
}
final class InputSurface: NSView {
  var onKey: ((UInt16, Bool) -> Void)?
  var onGesture: ((String) -> Void)?
  var onTouches: (([CGPoint]) -> Void)?
  var onBlur: (() -> Void)?
  var onLayout: ((Bool) -> Void)?
  private var monitor: Any?
  private var resignObserver: NSObjectProtocol?
  private var modifiers = Set<UInt16>()
  override var acceptsFirstResponder: Bool { true }
  override func resignFirstResponder() -> Bool {
    modifiers.removeAll()
    onBlur?()
    return super.resignFirstResponder()
  }
  override func viewDidMoveToWindow() {
    super.viewDidMoveToWindow()
    if let monitor {
      NSEvent.removeMonitor(monitor)
      self.monitor = nil
    }
    if let resignObserver {
      NotificationCenter.default.removeObserver(resignObserver)
      self.resignObserver = nil
    }
    guard let window else { return }
    resignObserver = NotificationCenter.default.addObserver(
      forName: NSWindow.didResignKeyNotification, object: window, queue: .main
    ) { [weak self] _ in
      self?.modifiers.removeAll()
      self?.onBlur?()
      self?.onTouches?([])
    }
    guard onKey != nil else { return }
    monitor = NSEvent.addLocalMonitorForEvents(matching: [
      .keyDown, .keyUp, .flagsChanged, .systemDefined,
    ]) { [weak self] event in
      guard let self, let window = self.window, window.isKeyWindow,
        window.firstResponder === self, event.window == nil || event.window === window
      else { return event }
      switch event.type {
      case .keyDown, .keyUp:
        if let keyboardType = event.cgEvent?.getIntegerValueField(.keyboardEventKeyboardType),
          keyboardType > 0, keyboardType <= Int64(Int16.max)
        {
          let layout = KBGetLayoutType(Int16(keyboardType))
          if layout == kKeyboardISO || layout == kKeyboardANSI {
            self.onLayout?(layout == kKeyboardISO)
          }
        }
        self.onKey?(event.keyCode, event.type == .keyDown)
        return nil
      case .flagsChanged:
        self.flagsChanged(with: event)
        return nil
      case .systemDefined:
        if event.subtype.rawValue == 8 {
          let code = UInt16(truncatingIfNeeded: event.data1 >> 16)
          let state = (event.data1 >> 8) & 0xff
          if state == 0xA || state == 0xB { self.onKey?(1000 + min(code, 64000), state == 0xA) }
        }
      default: break
      }
      return event
    }
    DispatchQueue.main.async { [weak self, weak window] in
      guard let self, let window, self.window === window else { return }
      window.makeFirstResponder(self)
    }
  }
  override func flagsChanged(with event: NSEvent) {
    let masks: [UInt16: (NSEvent.ModifierFlags, UInt)] = [
      54: (.command, 0x10), 55: (.command, 0x08), 56: (.shift, 0x02), 60: (.shift, 0x04),
      58: (.option, 0x20), 61: (.option, 0x40), 59: (.control, 0x01), 62: (.control, 0x2000),
      57: (.capsLock, 0), 63: (.function, 0),
    ]
    guard let (flag, side) = masks[event.keyCode] else { return }
    let pressed: Bool
    if side == 0 {
      pressed = event.modifierFlags.contains(flag)
    } else {
      let pairMask: UInt =
        flag == .shift ? 0x06 : flag == .command ? 0x18 : flag == .option ? 0x60 : 0x2001
      let sides = event.modifierFlags.rawValue & pairMask
      pressed =
        sides != 0
        ? sides & side != 0
        : event.modifierFlags.contains(flag) && !modifiers.contains(event.keyCode)
    }
    if pressed { modifiers.insert(event.keyCode) } else { modifiers.remove(event.keyCode) }
    onKey?(event.keyCode, pressed)
  }
  override func mouseDown(with event: NSEvent) {
    window?.makeFirstResponder(self)
    onGesture?("Основное нажатие")
  }
  override func mouseUp(with event: NSEvent) { onGesture?("Отпускание") }
  override func rightMouseDown(with event: NSEvent) {
    onGesture?("Вторичное нажатие")
  }
  override func mouseDragged(with event: NSEvent) { onGesture?("Перетаскивание") }
  override func scrollWheel(with event: NSEvent) {
    onGesture?(
      "Прокрутка · Δx \(Int(event.scrollingDeltaX)), Δy \(Int(event.scrollingDeltaY))"
    )
  }
  override func magnify(with event: NSEvent) {
    onGesture?("Щипок · " + unit(event.magnification * 100, "%", 1))
  }
  override func rotate(with event: NSEvent) {
    onGesture?("Поворот · " + unit(Double(event.rotation), "°", 1))
  }
  override func pressureChange(with event: NSEvent) {
    onGesture?("Сила нажатия · " + unit(Double(event.pressure) * 100, "%"))
  }
  override func touchesBegan(with event: NSEvent) { touches(event) }
  override func touchesMoved(with event: NSEvent) { touches(event) }
  override func touchesEnded(with event: NSEvent) { touches(event) }
  override func touchesCancelled(with event: NSEvent) { touches(event) }
  private func touches(_ event: NSEvent) {
    onTouches?(
      event.touches(matching: .touching, in: self).map {
        CGPoint(x: $0.normalizedPosition.x, y: 1 - $0.normalizedPosition.y)
      })
  }

}
struct InputPad: NSViewRepresentable {
  var onKey: ((UInt16, Bool) -> Void)? = nil
  var onGesture: ((String) -> Void)? = nil
  var onTouches: (([CGPoint]) -> Void)? = nil
  var onBlur: (() -> Void)? = nil
  var onLayout: ((Bool) -> Void)? = nil
  func makeNSView(context: Context) -> InputSurface {
    let v = InputSurface()
    v.allowedTouchTypes = onTouches == nil ? [] : [.indirect]
    v.wantsRestingTouches = onTouches != nil
    updateNSView(v, context: context)
    return v
  }
  func updateNSView(_ v: InputSurface, context: Context) {
    v.onKey = onKey
    v.onGesture = onGesture
    v.onTouches = onTouches
    v.onBlur = onBlur
    v.onLayout = onLayout
  }
}
struct KeyboardTest: View {
  struct Key: Identifiable {
    let id: UInt16, label: String, weight: CGFloat
    init(_ id: UInt16, _ label: String, _ weight: CGFloat = 1) {
      self.id = id
      self.label = label
      self.weight = weight
    }
  }
  enum Layout: String, CaseIterable {
    case auto = "Авто"
    case ansi = "ANSI"
    case iso = "ISO"
  }
  @ViewState var layout: Layout = .auto
  @ViewState var detectedISO = KBGetLayoutType(Int16(LMGetKbdType())) == kKeyboardISO
  var useISO: Bool { layout == .iso || (layout == .auto && detectedISO) }
  let systemKeys: [(UInt16, String, String)] = [
    (1003, "sun.min", "Уменьшить яркость"), (1002, "sun.max", "Увеличить яркость"),
    (1022, "light.min", "Уменьшить подсветку клавиатуры"),
    (1021, "light.max", "Увеличить подсветку клавиатуры"),
    (1018, "backward.end.fill", "Предыдущий трек"), (1016, "playpause.fill", "Пуск или пауза"),
    (1017, "forward.end.fill", "Следующий трек"), (1007, "speaker.slash.fill", "Без звука"),
    (1001, "speaker.wave.1.fill", "Тише"), (1000, "speaker.wave.3.fill", "Громче"),
  ]
  let standardRows: [[Key]] = [
    [
      .init(53, "esc", 1.5), .init(122, "F1"), .init(120, "F2"), .init(99, "F3"), .init(118, "F4"),
      .init(96, "F5"), .init(97, "F6"), .init(98, "F7"), .init(100, "F8"), .init(101, "F9"),
      .init(109, "F10"), .init(103, "F11"), .init(111, "F12"),
    ],
    [
      .init(50, "`"), .init(18, "1"), .init(19, "2"), .init(20, "3"), .init(21, "4"),
      .init(23, "5"), .init(22, "6"), .init(26, "7"), .init(28, "8"), .init(25, "9"),
      .init(29, "0"), .init(27, "−"), .init(24, "="), .init(51, "⌫", 1.5),
    ],
    [
      .init(48, "tab", 1.5), .init(12, "Q"), .init(13, "W"), .init(14, "E"), .init(15, "R"),
      .init(17, "T"), .init(16, "Y"), .init(32, "U"), .init(34, "I"), .init(31, "O"),
      .init(35, "P"), .init(33, "["), .init(30, "]"), .init(42, "\\"),
    ],
    [
      .init(57, "caps", 1.6), .init(0, "A"), .init(1, "S"), .init(2, "D"), .init(3, "F"),
      .init(5, "G"), .init(4, "H"), .init(38, "J"), .init(40, "K"), .init(37, "L"), .init(41, ";"),
      .init(39, "'"), .init(36, "↵", 1.9),
    ],
    [
      .init(56, "⇧", 1.6), .init(10, "§ ±", 0.9), .init(6, "Z"), .init(7, "X"), .init(8, "C"),
      .init(9, "V"), .init(11, "B"), .init(45, "N"), .init(46, "M"), .init(43, ","), .init(47, "."),
      .init(44, "/"), .init(60, "⇧", 2),
    ],
    [
      .init(63, "fn"), .init(59, "⌃"), .init(58, "⌥"), .init(55, "⌘", 1.3), .init(49, "Пробел", 4),
      .init(54, "⌘", 1.3), .init(61, "⌥"), .init(123, "←"), .init(126, "↑"), .init(125, "↓"),
      .init(124, "→"),
    ],
  ]
  var rows: [[Key]] {
    var rows = standardRows
    if !useISO { rows[4].removeAll { $0.id == 10 } }
    return rows
  }
  @ViewState var pressed = Set<UInt16>()
  @ViewState var tested = Set<UInt16>()
  @ViewState var last: UInt16?
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text("Щёлкните по схеме и нажимайте клавиши. Проверенные клавиши остаются подсвеченными.")
        .foregroundStyle(.secondary)
      HStack {
        Text(useISO ? "Физическая схема ISO" : "Физическая схема ANSI").font(.callout)
        Spacer()
        Picker("Раскладка", selection: $layout) {
          ForEach(Layout.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).frame(width: 200)
      }
      VStack(spacing: 6) {
        HStack(spacing: 5) {
          ForEach(systemKeys, id: \.0) { key in
            Image(systemName: key.1).accessibilityLabel(key.2)
              .frame(maxWidth: .infinity).frame(height: 34)
              .background(
                green.opacity(
                  pressed.contains(key.0) ? 0.55 : tested.contains(key.0) ? 0.22 : 0.07),
                in: RoundedRectangle(cornerRadius: 8))
          }
        }
        ForEach(rows.indices, id: \.self) { index in
          let row = rows[index]
          GeometryReader { g in
            HStack(spacing: 5) {
              ForEach(row) { key in
                Text(key.label).font(.system(size: 12, weight: .medium))
                  .frame(
                    width: max(
                      1,
                      (g.size.width - 5 * Double(row.count - 1)) * key.weight
                        / row.reduce(0) { $0 + $1.weight }), height: g.size.height
                  )
                  .background(
                    green.opacity(
                      pressed.contains(key.id) ? 0.55 : tested.contains(key.id) ? 0.22 : 0.07),
                    in: RoundedRectangle(cornerRadius: 8))
              }
            }
          }.frame(height: index == 0 ? 30 : 42)
        }
      }.padding(12).background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 17))
        .overlay {
          InputPad(
            onKey: { id, down in
              if down {
                pressed.insert(id)
                tested.insert(id)
                last = id
              } else {
                pressed.remove(id)
              }
            }, onBlur: { pressed = [] }, onLayout: { detectedISO = $0 }
          ).accessibilityLabel("Поле проверки клавиатуры")
        }
      HStack {
        Text(
          last.map { id in systemKeys.first { $0.0 == id }?.2 ?? "Код последней клавиши · \(id)" }
            ?? "Ожидание нажатия"
        ).foregroundStyle(
          .secondary)
        Spacer()
        Button("Сбросить") {
          tested = []
          pressed = []
          last = nil
        }
      }
    }
  }
}
struct TrackpadTest: View {
  @ViewState var contacts = [CGPoint]()
  @ViewState var event = "Ожидание касаний"
  var body: some View {
    VStack(alignment: .leading, spacing: 14) {
      Text(
        "Начните жест над схемой. Положение точек соответствует касаниям на поверхности трекпада."
      )
      .foregroundStyle(.secondary)
      ViewThatFits(in: .horizontal) {
        surface.frame(width: 550, height: 330)
        surface.frame(height: 285)
      }.frame(maxWidth: .infinity, alignment: .center)
      HStack {
        Label(event, systemImage: "hand.point.up.left")
        Spacer()
        Text("Касаний · \(contacts.count)").monospacedDigit()
      }.font(.callout).foregroundStyle(.secondary)
    }.frame(maxHeight: .infinity, alignment: .top)
  }
  var surface: some View {
    GeometryReader { g in
      ZStack {
        RoundedRectangle(cornerRadius: 28).fill(green.opacity(contacts.isEmpty ? 0.07 : 0.13))
        RoundedRectangle(cornerRadius: 28).strokeBorder(Color.primary.opacity(0.13))
        ForEach(contacts.indices, id: \.self) { i in
          let p = contacts[i]
          Circle().fill(green.opacity(0.25)).overlay { Circle().fill(green).padding(7) }
            .frame(width: 29, height: 29)
            .position(x: 15 + p.x * (g.size.width - 30), y: 15 + p.y * (g.size.height - 30))
        }
        if contacts.isEmpty {
          Image(systemName: "hand.point.up.left").font(.system(size: 34)).foregroundStyle(.tertiary)
        }
        InputPad(onGesture: { event = $0 }, onTouches: { contacts = $0 })
          .accessibilityLabel("Поле проверки трекпада")
      }.clipShape(RoundedRectangle(cornerRadius: 28))
    }
  }
}
struct Diagnostics: View {
  @StateObject var media = MediaTest()
  @ViewState var selected = "Динамики"
  let tabs = ["Динамики", "Микрофон", "Камера", "Клавиатура", "Трекпад"]
  var body: some View {
    VStack(alignment: .leading, spacing: 16) {
      Text("Проверки").font(.system(size: 30, weight: .bold))
      HStack(spacing: 8) {
        ForEach(tabs, id: \.self) { tab in
          Button {
            selected = tab
          } label: {
            Text(tab).font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
              .background(
                green.opacity(selected == tab ? 0.20 : 0.06), in: RoundedRectangle(cornerRadius: 12)
              )
              .contentShape(Rectangle())
          }.buttonStyle(.plain).accessibilityAddTraits(selected == tab ? .isSelected : [])
        }
      }
      switch selected {
      case "Камера":
        HStack {
          mediaButton(.video)
          Text(media.status).foregroundStyle(.secondary)
        }
        ZStack {
          Color.black.opacity(0.82)
          if media.active {
            Preview(session: media.capture)
          } else {
            Image(systemName: "video").font(.system(size: 40)).foregroundStyle(.white.opacity(0.55))
          }
        }.clipShape(RoundedRectangle(cornerRadius: 22)).frame(
          maxWidth: .infinity, maxHeight: .infinity)
      case "Клавиатура": ScrollView { KeyboardTest() }
      case "Трекпад": TrackpadTest()
      default:
        Panel {
          VStack(alignment: .leading, spacing: 16) {
            Text(selected).font(.title2.bold())
            if selected == "Динамики" {
              Text("Звук воспроизводится через устройство вывода, выбранное в macOS.")
                .foregroundStyle(.secondary)
              HStack {
                Button("Левый канал") { media.tone(false) }
                Button("Правый канал") { media.tone(true) }
              }
            } else {
              ProgressView(value: media.level).tint(green)
              Text("Уровень входа · −60…0 dBFS").font(.caption)
              mediaButton(.audio)
            }
            Text(media.status).foregroundStyle(.secondary)
          }
        }
      }
      if selected != "Камера" && selected != "Трекпад" { Spacer(minLength: 0) }
    }.onChange(of: selected) { _, _ in
      media.stop()
      media.status = "Готово к проверке"
    }.onDisappear { media.stop() }
  }
  func mediaButton(_ type: AVMediaType) -> some View {
    Button(media.active ? "Остановить" : "Начать проверку") {
      if media.active { media.stop() } else { media.start(type) }
    }
  }
}

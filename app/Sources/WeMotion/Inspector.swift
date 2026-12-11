import SwiftUI

struct Inspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        Form {
            if let id = model.selection, model.scene.layers.contains(where: { $0.id == id }) {
                LayerInspector(d: model.layerBinding(id))
                    .id(id)
            } else {
                SceneInspector()
            }
        }
        .formStyle(.grouped)
    }
}

// MARK: - Сцена

struct SceneInspector: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let p = $model.scene.props
        Section("Холст") {
            Menu("Размер: \(Int(model.scene.width))×\(Int(model.scene.height))") {
                Button("1920×1080 — горизонтальное") { set(1920, 1080) }
                Button("1080×1920 — вертикальное (Reels, Shorts)") { set(1080, 1920) }
                Button("1080×1080 — квадрат") { set(1080, 1080) }
                Button("3840×2160 — 4K") { set(3840, 2160) }
            }
            NumField(label: "Ширина", value: p.num("width", 1920))
            NumField(label: "Высота", value: p.num("height", 1080))
            NumField(label: "FPS", value: p.num("fps", 30))
            NumField(label: "Длительность, с", value: p.num("duration", 3))
            ColorPicker("Фон превью", selection: p.color("preview_bg", "#2B2F3A"), supportsOpacity: false)
        }
        Section("Файл") {
            Text(model.fileURL?.path ?? "не сохранён").font(.caption).textSelection(.enabled)
            Text("Слоёв: \(model.scene.layers.count)").foregroundStyle(.secondary)
        }
        Section("Движок") {
            Text(model.root.path).font(.caption).textSelection(.enabled)
            HStack {
                Button("Другая папка…") { model.chooseEngineRoot() }
                Button("Перезапустить") { model.restartEngine() }
                    .help("Нужно после правок в motion/*.py — например, нового пресета")
            }
        }
    }

    private func set(_ w: Double, _ h: Double) {
        model.scene.props["width"] = .number(w); model.scene.props["height"] = .number(h)
    }
}

// MARK: - Слой

struct LayerInspector: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var type: String { d["type"]?.string ?? "" }

    var body: some View {
        switch type {
        case "text": TextSection(d: $d)
        case "image": ImageSection(d: $d)
        case "shape": ShapeSection(d: $d)
        default: Text("Неизвестный тип слоя: \(type)")
        }
        if type != "image" { FillSection(d: $d) }
        if type == "text" { StrokeShadowSection(d: $d) }
        Section("Положение") {
            let c = [(model.scene.width / 2).rounded(), (model.scene.height / 2).rounded()]
            NumField(label: "X центра", value: $d.item("position", 0, c))
            NumField(label: "Y центра", value: $d.item("position", 1, c))
            NumField(label: "Старт слоя, с", value: $d.num("start", 0))
            Button("По центру") { d["position"] = .array(c.map { .number($0) }) }
        }
        AnimEditor(title: "Появление", key: "in", kind: .enter, d: $d)
        AnimEditor(title: "Пока на экране", key: "idle", kind: .idle, d: $d)
        AnimEditor(title: "Исчезновение", key: "out", kind: .out, d: $d)
    }
}

struct TextSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Текст") {
            TextEditor(text: $d.str("text", ""))
                .font(.body).frame(minHeight: 50, maxHeight: 90)
            HStack {
                TextField("Шрифт", text: $d.str("font", "Inter-ExtraBold"))
                Menu {
                    let inter = model.catalog.fonts.filter { $0.hasPrefix("Inter") }
                    if !inter.isEmpty {
                        Section("Inter") { ForEach(inter, id: \.self) { f in Button(f) { d["font"] = .string(f) } } }
                    }
                    Section("Все шрифты") {
                        ForEach(model.catalog.fonts, id: \.self) { f in Button(f) { d["font"] = .string(f) } }
                    }
                } label: { Image(systemName: "textformat") }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let f = d["font"]?.string, !model.catalog.fonts.isEmpty, !model.catalog.fonts.contains(f), !f.contains("/") {
                Text("Шрифт «\(f)» не найден").font(.caption).foregroundStyle(.red)
            }
            NumField(label: "Размер", value: $d.num("size", 160))
            Picker("Анимировать по", selection: $d.str("split", "chars")) {
                Text("буквам").tag("chars"); Text("словам").tag("words"); Text("строкам").tag("lines")
            }
            Picker("Выравнивание", selection: $d.str("align", "center")) {
                Text("слева").tag("left"); Text("по центру").tag("center"); Text("справа").tag("right")
            }
            NumField(label: "Трекинг", value: $d.num("tracking", 0))
            NumField(label: "Межстрочный", value: $d.num("line_height", 1.15))
        }
    }
}

struct ImageSection: View {
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    var body: some View {
        Section("Картинка") {
            HStack {
                Text(d["src"]?.string ?? "—").lineLimit(2).truncationMode(.middle).font(.caption)
                Spacer()
                Button("Заменить…") {
                    let p = NSOpenPanel(); p.allowedContentTypes = [.image]
                    if p.runModal() == .OK, let u = p.url { d["src"] = .string(model.relativePath(u)) }
                }
            }
            NumField(label: "Ширина, px", value: $d.num("width", 500))
        }
    }
}

struct ShapeSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Фигура") {
            Picker("Форма", selection: $d.str("shape", "rect")) {
                Text("прямоугольник").tag("rect"); Text("эллипс").tag("ellipse")
            }
            NumField(label: "Ширина", value: $d.item("size", 0, [400, 40]))
            NumField(label: "Высота", value: $d.item("size", 1, [400, 40]))
            NumField(label: "Скругление", value: $d.num("radius", 0))
        }
    }
}

struct FillSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Заливка") {
            Picker("Тип", selection: Binding(
                get: { d["gradient"] != nil },
                set: { g in
                    if g {
                        let c = d["color"]?.string ?? "#FFFFFF"
                        d["gradient"] = .array([.string(c), .string("#FF8A1F")])
                    } else { d["gradient"] = nil }
                })) {
                Text("цвет").tag(false); Text("градиент").tag(true)
            }
            .pickerStyle(.segmented)
            if d["gradient"] != nil {
                ColorPicker("Сверху", selection: $d.gradientColor("gradient", 0), supportsOpacity: false)
                ColorPicker("Снизу", selection: $d.gradientColor("gradient", 1), supportsOpacity: false)
            } else {
                ColorPicker("Цвет", selection: $d.color("color", "#FFFFFF"), supportsOpacity: false)
            }
        }
    }
}

struct StrokeShadowSection: View {
    @Binding var d: Dict

    var body: some View {
        Section("Обводка") {
            Toggle("Обводка", isOn: $d.has("stroke") { .object(["width": .number(8), "color": .string("#1B1B2F")]) })
            if d["stroke"] != nil {
                NumField(label: "Толщина", value: $d.obj("stroke").num("width", 8))
                ColorPicker("Цвет обводки", selection: $d.obj("stroke").color("color", "#000000"), supportsOpacity: false)
            }
        }
        Section("Тень") {
            Toggle("Тень", isOn: $d.has("shadow") {
                .object(["offset": .array([.number(8), .number(10)]), "blur": .number(6), "opacity": .number(0.5), "color": .string("#000000")])
            })
            if d["shadow"] != nil {
                let s = $d.obj("shadow")
                NumField(label: "Сдвиг X", value: s.item("offset", 0, [6, 8]))
                NumField(label: "Сдвиг Y", value: s.item("offset", 1, [6, 8]))
                NumField(label: "Размытие", value: s.num("blur", 0))
                NumField(label: "Плотность 0…1", value: s.num("opacity", 0.6))
                ColorPicker("Цвет тени", selection: s.color("color", "#000000"), supportsOpacity: false)
            }
        }
    }
}

// MARK: - Анимация

struct AnimEditor: View {
    enum Kind { case enter, idle, out }
    let title: String
    let key: String
    let kind: Kind
    @Binding var d: Dict
    @EnvironmentObject var model: AppModel

    private var presets: [PresetInfo] { kind == .idle ? model.catalog.idle : model.catalog.enter }
    private var current: String { d[key]?.object?["preset"]?.string ?? "" }
    private var info: PresetInfo? { presets.first { $0.name == current } }

    var body: some View {
        Section(title) {
            Picker("Пресет", selection: Binding(get: { current }, set: setPreset)) {
                Text("— нет —").tag("")
                ForEach(presets) { p in Text(p.name).tag(p.name) }
            }
            if let info {
                if !info.doc.isEmpty { Text(info.doc).font(.caption).foregroundStyle(.secondary) }
                let a = $d.obj(key)
                if kind == .out {
                    NumField(label: "Начать на, с", value: a.num("at", max(model.scene.duration - 0.5, 0)))
                }
                if kind != .idle {
                    NumField(label: "Длительность, с", value: a.num("duration", kind == .out ? 0.4 : 0.6))
                    NumField(label: "Шаг между буквами, с", value: a.num("stagger", kind == .out ? 0 : 0.05))
                    Picker("Easing", selection: a.str("easing", kind == .out ? "inCubic" : info.easing)) {
                        ForEach(model.catalog.easings, id: \.self) { Text($0).tag($0) }
                    }
                }
                if kind == .enter {
                    NumField(label: "Задержка, с", value: a.num("delay", 0))
                    Picker("Порядок", selection: a.str("order", "forward")) {
                        Text("по порядку").tag("forward"); Text("с конца").tag("reverse")
                        Text("от центра").tag("center"); Text("случайно").tag("random")
                    }
                }
                ForEach(info.params, id: \.key) { p in
                    ParamField(key: p.key, def: p.value, params: a.obj("params"))
                }
            }
        }
    }

    private func setPreset(_ name: String) {
        if name.isEmpty { d[key] = nil; return }
        var a = d[key]?.object ?? [:]
        a["preset"] = .string(name)
        // параметры прошлого пресета новому не нужны
        let known = Set(presets.first { $0.name == name }?.params.map { $0.key } ?? [])
        if var ps = a["params"]?.object {
            ps = ps.filter { known.contains($0.key) }
            a["params"] = ps.isEmpty ? nil : .object(ps)
        }
        if kind != .idle { a["easing"] = nil }
        if kind == .out && a["at"] == nil { a["at"] = .number(max((model.scene.duration - 0.5) * 100, 0).rounded() / 100) }
        d[key] = .object(a)
    }
}

struct ParamField: View {
    let key: String
    let def: JSONValue
    @Binding var params: Dict

    static let names = ["height": "Высота падения", "fall": "Доля падения", "squash": "Сплющивание",
                        "amp": "Амплитуда", "speed": "Скорость", "phase": "Сдвиг фазы", "distance": "Дистанция",
                        "tilt": "Наклон", "angle": "Угол", "from_scale": "Начальный масштаб", "scale": "Масштаб",
                        "radius": "Размытие", "from": "Откуда"]

    var label: String { Self.names[key] ?? key }

    var body: some View {
        if key == "from" {
            Picker(label, selection: $params.str(key, def.string ?? "left")) {
                Text("слева").tag("left"); Text("справа").tag("right"); Text("сверху").tag("up"); Text("снизу").tag("down")
            }
        } else if let n = def.double {
            NumField(label: label, value: $params.num(key, n))
        } else {
            LabeledContent(label) { TextField("", text: $params.str(key, def.string ?? "")) }
        }
    }
}

struct NumField: View {
    let label: String
    @Binding var value: Double

    var body: some View {
        LabeledContent(label) {
            TextField("", value: $value, format: .number.precision(.fractionLength(0...3)))
                .multilineTextAlignment(.trailing)
                .frame(width: 90)
        }
    }
}

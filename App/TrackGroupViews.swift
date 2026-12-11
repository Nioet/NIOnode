import MusikEngine
import SwiftUI

/// Was gezogen wird: eine Spur oder eine ganze Gruppe (als Text, damit SwiftUI-Drag & Drop reicht)
enum TrackDragItem: Equatable {
    case track(Int)
    case group(UUID)

    init?(_ string: String) {
        if string.hasPrefix("nio-track:"), let t = Int(string.dropFirst(10)) {
            self = .track(t)
        } else if string.hasPrefix("nio-group:"), let id = UUID(uuidString: String(string.dropFirst(10))) {
            self = .group(id)
        } else {
            return nil
        }
    }

    var string: String {
        switch self {
        case .track(let t): "nio-track:\(t)"
        case .group(let id): "nio-group:\(id.uuidString)"
        }
    }
}

extension TrackGroup {
    var swiftColor: Color {
        let c = TrackGroup.palette[color.clamped(to: 0...(TrackGroup.palette.count - 1))]
        return Color(red: c.r, green: c.g, blue: c.b)
    }
}

extension Session {
    /// Spur, die in der Anzeige auf `t` folgt (nil = `t` ist die letzte)
    func trackAfter(_ t: Int) -> Int? {
        let order = visibleTracks
        guard let i = order.firstIndex(of: t), i + 1 < order.count else { return nil }
        return order[i + 1]
    }

    /// Ablegen auf einer Spur: davor (bzw. dahinter) und in deren Gruppe
    @discardableResult
    func drop(_ items: [String], onTrack target: Int, after: Bool) -> Bool {
        guard let item = items.compactMap(TrackDragItem.init).first else { return false }
        let before = after ? trackAfter(target) : target
        switch item {
        case .track(let t):
            guard t != target else { return false }
            moveTrack(t, before: before == t ? trackAfter(t) : before, group: group(of: target)?.id)
        case .group(let id):
            if let b = before { moveGroup(id, before: b) } else { moveGroup(id, before: nil) }
        }
        return true
    }

    /// Ablegen auf einer Gruppe: Spur kommt ans Ende der Gruppe, Gruppe davor
    @discardableResult
    func drop(_ items: [String], onGroup id: UUID) -> Bool {
        guard let item = items.compactMap(TrackDragItem.init).first else { return false }
        let members = self.members(of: id)
        switch item {
        case .track(let t):
            let last = members.last { $0 != t }
            moveTrack(t, before: last.flatMap { trackAfter($0) }, group: id)
        case .group(let other):
            guard other != id, let first = members.first else { return false }
            moveGroup(other, before: first)
        }
        return true
    }

    /// Ablegen hinter der letzten Spur: ans Ende, ohne Gruppe
    @discardableResult
    func dropAtEnd(_ items: [String]) -> Bool {
        guard let item = items.compactMap(TrackDragItem.init).first else { return false }
        switch item {
        case .track(let t): moveTrack(t, before: nil, group: nil)
        case .group(let id): moveGroup(id, before: nil)
        }
        return true
    }
}

/// Rechtsklick-Einträge einer Spur: Gruppen bilden, hinzufügen, verlassen
struct TrackGroupMenu: View {
    @Environment(Session.self) private var session
    let track: Int

    var body: some View {
        let current = session.group(of: track)
        let others = session.visibleTracks.filter { $0 != track }
        Button("Neue Gruppe mit dieser Spur") { session.createGroup(tracks: [track]) }
        if !others.isEmpty {
            Menu("Neue Gruppe mit …") {
                ForEach(others, id: \.self) { t in
                    Button(session.voices[t].name) { session.createGroup(tracks: [track, t]) }
                }
            }
        }
        let groups = session.visibleGroups.filter { $0.id != current?.id }
        if !groups.isEmpty {
            Menu("Zu Gruppe hinzufügen") {
                ForEach(groups) { g in
                    Button(g.name) { session.drop([TrackDragItem.track(track).string], onGroup: g.id) }
                }
            }
        }
        if let current {
            Button("Aus „\(current.name)“ entfernen") { session.removeFromGroup(track: track) }
        }
    }
}

/// Kopf einer Gruppe: Zuklapp-Pfeil, Name, Anzahl, Stumm/Solo. Ziehen verschiebt die ganze Gruppe.
/// Umbenennen: Doppelklick auf den Namen oder Rechtsklick → Umbenennen.
struct GroupTitle: View {
    @Environment(Session.self) private var session
    let group: TrackGroup
    var compact = false
    /// M/S rechts im Titel (aus = der Aufrufer zeigt sie selbst, z. B. in schmalen Spalten)
    var toggles = true
    @State private var editing = false
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        let muted = session.isGroupMuted(group.id)
        let solo = session.isGroupSolo(group.id)
        let count = session.members(of: group.id).count
        HStack(spacing: 4) {
            Button(action: toggleCollapsed) {
                Image(systemName: group.collapsed ? "chevron.right" : "chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 14, height: 14)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(group.collapsed ? "Aufklappen" : "Zuklappen")
            Image(systemName: "folder.fill").font(.system(size: 9)).foregroundStyle(group.swiftColor)
            if editing {
                TextField("Gruppe", text: $draft)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 11, weight: .semibold))
                    .controlSize(.small)
                    .focused($fieldFocused)
                    .onSubmit(finish)
                    #if os(macOS)
                    .onExitCommand { editing = false }
                    #endif
                    .onChange(of: fieldFocused) { _, on in if !on { finish() } }
                    .frame(minWidth: 60)
            } else {
                Text(group.name)
                    .font(.system(size: 11, weight: .semibold))
                    .lineLimit(1)
                    .onTapGesture(count: 2, perform: startEditing)
                    .help("Doppelklick: umbenennen")
            }
            if group.collapsed || !compact {
                Text("\(count)")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .help("\(count) Spuren in der Gruppe")
            }
            Spacer(minLength: 2)
            if toggles {
                GroupToggle(label: "M", on: muted, color: .red) { session.setGroupMuted(group.id, !muted) }
                    .help("Ganze Gruppe stumm")
                GroupToggle(label: "S", on: solo, color: .yellow) { session.setGroupSolo(group.id, !solo) }
                    .help("Ganze Gruppe solo")
            }
        }
        .padding(.horizontal, toggles ? 5 : 0)
        .contentShape(Rectangle())
        // Klick auf die farbige Fläche klappt auf/zu (wie der Pfeil)
        .onTapGesture { if !editing { toggleCollapsed() } }
        .contextMenu { GroupContextMenu(group: group, rename: startEditing) }
    }

    private func toggleCollapsed() {
        withAnimation(.easeInOut(duration: 0.18)) { session.setGroupCollapsed(group.id, !group.collapsed) }
    }

    private func startEditing() {
        draft = group.name
        editing = true
        DispatchQueue.main.async { fieldFocused = true }
    }

    private func finish() {
        guard editing else { return }
        editing = false
        let name = draft.trimmingCharacters(in: .whitespaces)
        if !name.isEmpty, name != group.name {
            session.checkpoint()
            session.renameGroup(group.id, name)
        }
    }
}

/// M/S einer ganzen Gruppe
struct GroupMuteSolo: View {
    @Environment(Session.self) private var session
    let group: TrackGroup

    var body: some View {
        let muted = session.isGroupMuted(group.id)
        let solo = session.isGroupSolo(group.id)
        HStack(spacing: 4) {
            GroupToggle(label: "M", on: muted, color: .red) { session.setGroupMuted(group.id, !muted) }
                .help("Ganze Gruppe stumm")
            GroupToggle(label: "S", on: solo, color: .yellow) { session.setGroupSolo(group.id, !solo) }
                .help("Ganze Gruppe solo")
        }
    }
}

struct GroupContextMenu: View {
    @Environment(Session.self) private var session
    let group: TrackGroup
    var rename: (() -> Void)?

    var body: some View {
        if let rename { Button("Umbenennen …", action: rename) }
        Button(group.collapsed ? "Aufklappen" : "Zuklappen") { session.setGroupCollapsed(group.id, !group.collapsed) }
        Menu("Farbe") {
            ForEach(TrackGroup.palette.indices, id: \.self) { i in
                Button {
                    session.setGroupColor(group.id, i)
                } label: {
                    if i == group.color {
                        Label(TrackGroup.palette[i].name, systemImage: "checkmark")
                    } else {
                        Text(TrackGroup.palette[i].name)
                    }
                }
            }
        }
        Menu("Durch Kit ersetzen") {
            ForEach(DrumKit.all) { kit in
                Button("\(kit.name) – \(kit.style)") { session.replaceGroup(group.id, with: kit) }
            }
        }
        .help("Löscht die Spuren der Gruppe und legt an derselben Stelle das gewählte Kit an")
        Divider()
        Button("Gruppe auflösen") { session.ungroup(group.id) }
            .help("Die Spuren bleiben erhalten, nur die Gruppe verschwindet")
        Button("Gruppe mit allen Spuren löschen", role: .destructive) { session.deleteGroup(group.id) }
    }
}

// MARK: - Live-Umstellen per Ziehen

/// Laufendes Ziehen einer Spur oder Gruppe: die anderen rücken schon beim Ziehen zur Seite
@MainActor
struct RowDrag: Equatable {
    var item: Session.SongRow
    /// Reihe beim Start (nur Spuren/Gruppenköpfe, die umgestellt werden können)
    var rows: [Session.SongRow]
    var start: Int
    var size: Int
    var offset: CGFloat = 0
    var preview: [Session.SongRow]
    /// Spur über einer Gruppe losgelassen → kommt in diese Gruppe (ans Ende)
    var joinGroup: UUID?

    /// Steht diese Zeile im gezogenen Block?
    func carries(_ row: Session.SongRow, in session: Session) -> Bool {
        if row == item { return true }
        if case .group(let id) = item, let l = row.lane { return session.group(of: l)?.id == id }
        return false
    }

    /// Versatz einer Zeile: gezogener Block folgt der Maus, die anderen rücken um ganze Plätze
    func shift(_ row: Session.SongRow, unit: CGFloat, in session: Session) -> CGFloat {
        if carries(row, in: session) { return offset }
        var key = row
        if case .group(let id) = row, !rows.contains(row) {
            // Gruppenband im Tracker: rückt mit seiner ersten Spalte – nur wenn eine Gruppe gezogen wird
            guard case .group = item,
                  let first = rows.first(where: { $0.lane.map { session.group(of: $0)?.id == id } ?? false }) else { return 0 }
            key = first
        }
        guard let old = rows.firstIndex(of: key), let new = preview.firstIndex(of: key) else { return 0 }
        return CGFloat(new - old) * unit
    }
}

extension Session {
    func beginRowDrag(_ item: SongRow, rows: [SongRow]) -> RowDrag? {
        var probe = RowDrag(item: item, rows: rows, start: 0, size: 0, preview: rows)
        let block = rows.indices.filter { probe.carries(rows[$0], in: self) }
        guard let first = block.first else { return nil }
        probe.start = first
        probe.size = block.count
        return probe
    }

    func updateRowDrag(_ d: inout RowDrag, offset: CGFloat, unit: CGFloat) {
        d.offset = offset
        let center = Double(d.start) + Double(d.size) / 2 + Double(offset / unit)
        d.preview = reorderedRows(dragging: d.item, in: d.rows, center: center)
    }
}

/// Macht eine Zeile (Spur oder Gruppenkopf) live verschiebbar
struct LiveReorder: ViewModifier {
    @Environment(Session.self) private var session
    let row: Session.SongRow
    let rows: () -> [Session.SongRow]
    let vertical: Bool
    let unit: CGFloat
    let space: String
    @Binding var drag: RowDrag?
    /// Liefert die Gruppe unter der Maus, in die eine Spur aufgenommen würde
    var join: ((CGPoint) -> UUID?)?

    func body(content: Content) -> some View {
        let shift = drag?.shift(row, unit: unit, in: session) ?? 0
        let lifted = drag?.carries(row, in: session) == true
        content
            .offset(x: vertical ? 0 : shift, y: vertical ? shift : 0)
            .shadow(color: .black.opacity(lifted ? 0.5 : 0), radius: lifted ? 6 : 0, y: lifted ? 2 : 0)
            .zIndex(lifted ? 10 : 0)
            .animation(lifted ? nil : .easeInOut(duration: 0.16), value: shift)
            .gesture(
                DragGesture(minimumDistance: 5, coordinateSpace: .named(space))
                    .onChanged { v in
                        if drag == nil { drag = session.beginRowDrag(row, rows: rows()) }
                        guard var d = drag else { return }
                        session.updateRowDrag(&d, offset: vertical ? v.translation.height : v.translation.width, unit: unit)
                        d.joinGroup = nil
                        if let join, case .lane(let t) = row, let g = join(v.location), session.group(of: t)?.id != g {
                            d.joinGroup = g
                            d.preview = session.reorderedRows(joining: t, group: g, in: d.rows)
                        }
                        drag = d
                        #if os(macOS)
                        NSCursor.closedHand.set()
                        #endif
                    }
                    .onEnded { _ in
                        guard let d = drag else { return }
                        var t = Transaction()
                        t.disablesAnimations = true
                        withTransaction(t) {
                            if let g = d.joinGroup, case .lane(let track) = d.item {
                                session.joinGroup(track: track, group: g)
                            } else {
                                session.commitReorder(dragging: d.item, rows: d.preview)
                            }
                            drag = nil
                        }
                        #if os(macOS)
                        NSCursor.arrow.set()
                        #endif
                    }
            )
    }
}

extension View {
    func liveReorder(_ row: Session.SongRow, rows: @escaping () -> [Session.SongRow], vertical: Bool, unit: CGFloat,
                     space: String, drag: Binding<RowDrag?>, join: ((CGPoint) -> UUID?)? = nil) -> some View {
        modifier(LiveReorder(row: row, rows: rows, vertical: vertical, unit: unit, space: space, drag: drag, join: join))
    }
}

private struct GroupToggle: View {
    let label: String
    let on: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(label)
                .font(.system(size: 9, weight: .bold))
                .frame(width: 15, height: 13)
                .background(on ? color.opacity(0.8) : Color.white.opacity(0.1))
                .foregroundStyle(on ? Color.black : Color.secondary)
                .clipShape(RoundedRectangle(cornerRadius: 2))
        }
        .buttonStyle(.plain)
    }
}

/// Markierung, wo beim Ziehen abgelegt wird
struct DropMarker: View {
    let vertical: Bool

    var body: some View {
        if vertical {
            Rectangle().fill(Theme.accent).frame(width: 3)
        } else {
            Rectangle().fill(Theme.accent).frame(height: 3)
        }
    }
}

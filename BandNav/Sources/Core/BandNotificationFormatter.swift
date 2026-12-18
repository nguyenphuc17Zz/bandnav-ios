import Foundation

public struct BandAlertPayload: Equatable, Sendable {
    public let title: String
    public let body: String
    public let speechText: String
    public let doublePulse: Bool
    public let secondPulseTitle: String?
    public let secondPulseBody: String?

    public init(
        title: String,
        body: String,
        speechText: String,
        doublePulse: Bool = false,
        secondPulseTitle: String? = nil,
        secondPulseBody: String? = nil
    ) {
        self.title = title
        self.body = body
        self.speechText = speechText
        self.doublePulse = doublePulse
        self.secondPulseTitle = secondPulseTitle
        self.secondPulseBody = secondPulseBody
    }
}

/// Formats turn-by-turn events into ultra-readable Vietnamese cards tailored for Huawei Band 11 Pro (286x482).
/// Structure:
///   Title: "250m → QUẸO PHẢI" (or "50m ← QUẸO TRÁI NGAY")
///   Body:
///     "Trên: <đường đang đi>" (omitted if unnamed alley)
///     "Ra: <đường sắp quẹo ra>"
///     "Sau 40m ← Quẹo trái Trương Định!" (double turn) OR "Sau đó đi thẳng 1.2 km"
public enum BandNotificationFormatter {

    public static func format(event: NavigationEvent, settings: NavSettings) -> BandAlertPayload {
        switch event {
        case .started(let snapshot):
            return formatTurn(snapshot: snapshot, imminent: false, isStart: true, settings: settings)
        case .postTurnConfirmed(let snapshot):
            return formatPostTurnConfirmation(snapshot: snapshot, settings: settings)
        case .prepare(let snapshot):
            return formatTurn(snapshot: snapshot, imminent: false, isStart: false, settings: settings)
        case .countdownUpdate(let snapshot):
            return formatTurn(snapshot: snapshot, imminent: false, isStart: false, settings: settings, allowDoublePulse: false)
        case .imminent(let snapshot):
            return formatTurn(snapshot: snapshot, imminent: true, isStart: false, settings: settings)
        case .straightHeartbeat(let snapshot):
            return formatStraightHeartbeat(snapshot: snapshot, settings: settings)
        case .rerouteRequested:
            let sym = symbol(for: .uTurnLeft, style: settings.symbolStyle)
            let prefix = sym.isEmpty ? "" : "\(sym) "
            return BandAlertPayload(
                title: "\(prefix)LỆCH ĐƯỜNG",
                body: "Đang tìm đường mới…",
                speechText: "Bạn đã đi lệch đường, đang tính lại lộ trình."
            )
        case .gpsLost:
            return BandAlertPayload(
                title: "! MẤT GPS",
                body: "Chạy tiếp để tự bắt lại",
                speechText: "Mất tín hiệu GPS, vui lòng tiếp tục di chuyển."
            )
        case .arrived(let destinationName, let onRoad):
            let sym = symbol(for: .arrive, style: settings.symbolStyle)
            let prefix = sym.isEmpty ? "" : "\(sym) "
            let roadSpoken = onRoad.map { " trên \($0)" } ?? ""
            return BandAlertPayload(
                title: "\(prefix)ĐÃ TỚI NƠI!",
                body: destinationName,
                speechText: "Bạn đã đến \(destinationName)\(roadSpoken). Kết thúc dẫn đường."
            )
        case .idleAutoStopped(let nearDestination):
            let reason = nearDestination ? "Đã dừng gần đích" : "Đứng yên quá 10 phút"
            return BandAlertPayload(
                title: "■ ĐÃ TỰ DỪNG",
                body: "\(reason) • Đã tắt GPS",
                speechText: "Đã tự động dừng dẫn đường để tiết kiệm pin."
            )
        }
    }

    /// Formats an on-demand status refresh card (e.g., when pressing ⏭ on Band or "Bắn lại lên Band").
    public static func formatOnDemand(snapshot: NavigationSnapshot, settings: NavSettings) -> BandAlertPayload {
        let isImminent = snapshot.distanceToTurnMeters <= snapshot.imminentThresholdMeters
        return formatTurn(snapshot: snapshot, imminent: isImminent, isStart: false, settings: settings, allowDoublePulse: false)
    }

    /// Formats a quick network error alert when rerouting fails due to no internet.
    public static func formatRerouteNetworkError() -> BandAlertPayload {
        BandAlertPayload(
            title: "! KHÔNG CÓ MẠNG",
            body: "Không thể tìm lại đường.\nKiểm tra 4G/5G trên iPhone.",
            speechText: "Không có kết nối mạng để tính lại đường."
        )
    }

    /// Generates sample payloads to test font/emoji rendering on Huawei Band 11 Pro.
    public static func fontTestPayload(style: SymbolStyle) -> BandAlertPayload {
        switch style {
        case .unicode:
            return BandAlertPayload(
                title: "→ PHẢI • 250m",
                body: "Vào: Nguyễn Thị Minh Khai\n↑ → ← ↗ ↖ ↺ ◎",
                speechText: "Kiểm tra hiển thị bộ mũi tên chuẩn trên vòng tay."
            )
        case .emoji:
            return BandAlertPayload(
                title: "➡️ PHẢI • 250m",
                body: "Vào: Nguyễn Thị Minh Khai\n⬆️ ➡️ ⬅️ 🔄 🏁",
                speechText: "Kiểm tra hiển thị biểu tượng màu trên vòng tay."
            )
        case .textOnly:
            return BandAlertPayload(
                title: "PHẢI • 250m",
                body: "Vào: Nguyễn Thị Minh Khai\nThuần chữ VN (0 lỗi font)",
                speechText: "Kiểm tra hiển thị thuần chữ tiếng Việt trên vòng tay."
            )
        }
    }

    // MARK: - Core Turn Formatting (Ultra-Minimal 2-Line Glanceable Cards for Band 11 Pro)

    private static func formatTurn(
        snapshot: NavigationSnapshot,
        imminent: Bool,
        isStart: Bool,
        settings: NavSettings,
        allowDoublePulse: Bool = true
    ) -> BandAlertPayload {
        let distText = formatDistanceShort(snapshot.distanceToTurnMeters)
        let style = settings.symbolStyle
        let sym = symbol(for: snapshot.upcomingManeuver, style: style)
        let symPart = sym.isEmpty ? "" : "\(sym) "
        let shortAction = actionUltraShort(for: snapshot.upcomingManeuver)

        // Direction FIRST so the eye catches Left/Right in 0.1s on a narrow 286px wrist screen!
        // Distinguish "SẮP TỚI" (approaching destination 50m..250m away) from "ĐÃ TỚI NƠI!" (true arrival at 0m).
        let title: String
        if snapshot.upcomingManeuver == .arrive {
            title = imminent
                ? "\(symPart)SẮP TỚI! \(distText)"
                : "\(symPart)SẮP TỚI • \(distText)"
        } else if imminent {
            title = "\(symPart)\(shortAction) NGAY! \(distText)"
        } else {
            title = "\(symPart)\(shortAction) • \(distText)"
        }

        // Ultra-clean Body (MAX 1-2 short lines — zero clutter from previous road name during turns!)
        var lines: [String] = []
        let cleanTo = cleanName(snapshot.toRoadName)

        if let toRoad = cleanTo {
            if snapshot.upcomingManeuver == .arrive {
                lines.append(toRoad)
            } else {
                lines.append("Vào: \(toRoad)")
            }
        }

        if let lookAhead = snapshot.lookAheadTurn {
            let laDist = formatDistanceShort(lookAhead.distanceMeters)
            let laSym = symbol(for: lookAhead.maneuver, style: style)
            let laRoad = cleanName(lookAhead.roadName)
            if !laSym.isEmpty, let laRoad {
                lines.append("Sau \(laDist) \(laSym) \(laRoad)")
            } else {
                let laSymPart = laSym.isEmpty ? "" : "\(laSym) "
                let laVerb = actionTitleCase(for: lookAhead.maneuver)
                let roadPart = laRoad.map { " \($0)" } ?? ""
                lines.append("Sau \(laDist) \(laSymPart)\(laVerb)\(roadPart)")
            }
        } else if isStart {
            lines.append("\(formatDistanceShort(snapshot.remainingRouteMeters)) • \(formatMinutes(snapshot.remainingDurationSeconds))")
        }

        // Speech sentence keeps full natural Vietnamese phrasing for headphones
        let speech = buildSpeechSentence(snapshot: snapshot, imminent: imminent, isStart: isStart)

        // Double pulse ONLY at imminent milestone for left / sharp left / u-turn
        let shouldDoublePulse = allowDoublePulse &&
            imminent &&
            settings.doublePulseLeftUTurn &&
            snapshot.upcomingManeuver.requiresDoublePulseAtImminent

        let secondTitle: String? = shouldDoublePulse ? "\(symPart)\(shortAction) NGAY!" : nil
        let secondBody: String? = shouldDoublePulse ? (cleanTo.map { "Vào: \($0)" } ?? "Quẹo ngay") : nil

        return BandAlertPayload(
            title: title,
            body: lines.joined(separator: "\n"),
            speechText: speech,
            doublePulse: shouldDoublePulse,
            secondPulseTitle: secondTitle,
            secondPulseBody: secondBody
        )
    }

    private static func formatPostTurnConfirmation(snapshot: NavigationSnapshot, settings: NavSettings) -> BandAlertPayload {
        let distText = formatDistanceShort(snapshot.distanceToTurnMeters)
        let style = settings.symbolStyle
        let upSym = symbol(for: .straight, style: style)
        let upPart = upSym.isEmpty ? "" : "\(upSym) "
        let title = "\(upPart)THẲNG • \(distText)"

        var lines: [String] = []
        let cleanOn = cleanName(snapshot.onRoadName)
        let cleanTo = cleanName(snapshot.toRoadName)
        if let onRoad = cleanOn {
            lines.append(onRoad)
        }
        lines.append(nextTurnShortLine(snapshot: snapshot, cleanTo: cleanTo, style: style))

        let enteredSpoken = cleanOn.map { "Đã vào \($0). " } ?? ""
        let toSpoken = cleanTo.map { " ra \($0)" } ?? ""
        let speech: String
        if snapshot.upcomingManeuver == .arrive {
            speech = "\(enteredSpoken)Đi thẳng \(formatDistanceSpoken(snapshot.distanceToTurnMeters)) sẽ đến \(snapshot.destinationName)."
        } else {
            speech = "\(enteredSpoken)Đi thẳng \(formatDistanceSpoken(snapshot.distanceToTurnMeters)), rồi \(actionSpoken(for: snapshot.upcomingManeuver))\(toSpoken)."
        }

        return BandAlertPayload(
            title: title,
            body: lines.joined(separator: "\n"),
            speechText: speech
        )
    }

    private static func formatStraightHeartbeat(snapshot: NavigationSnapshot, settings: NavSettings) -> BandAlertPayload {
        let distText = formatDistanceShort(snapshot.distanceToTurnMeters)
        let style = settings.symbolStyle
        let upSym = symbol(for: .straight, style: style)
        let upPart = upSym.isEmpty ? "" : "\(upSym) "
        let title = "\(upPart)THẲNG • \(distText)"

        var lines: [String] = []
        let cleanOn = cleanName(snapshot.onRoadName)
        let cleanTo = cleanName(snapshot.toRoadName)
        if let onRoad = cleanOn {
            lines.append(onRoad)
        }
        lines.append(nextTurnShortLine(snapshot: snapshot, cleanTo: cleanTo, style: style))

        let onSpoken = cleanOn.map { " trên \($0)" } ?? ""
        let toSpoken = cleanTo.map { " ra \($0)" } ?? ""
        let speech = "Đi thẳng tiếp \(formatDistanceSpoken(snapshot.distanceToTurnMeters))\(onSpoken), rồi \(actionSpoken(for: snapshot.upcomingManeuver))\(toSpoken)."

        return BandAlertPayload(
            title: title,
            body: lines.joined(separator: "\n"),
            speechText: speech
        )
    }

    private static func nextTurnShortLine(snapshot: NavigationSnapshot, cleanTo: String?, style: SymbolStyle) -> String {
        if snapshot.upcomingManeuver == .arrive {
            let arrSym = symbol(for: .arrive, style: style)
            let arrPart = arrSym.isEmpty ? "" : "\(arrSym) "
            return "Rồi \(arrPart)\(cleanTo ?? snapshot.destinationName)"
        }
        let turnSym = symbol(for: snapshot.upcomingManeuver, style: style)
        if !turnSym.isEmpty, let toRoad = cleanTo {
            return "Rồi \(turnSym) \(toRoad)"
        }
        let turnPart = turnSym.isEmpty ? "" : "\(turnSym) "
        let turnVerb = actionTitleCase(for: snapshot.upcomingManeuver)
        let toPart = cleanTo.map { " \($0)" } ?? ""
        return "Rồi \(turnPart)\(turnVerb)\(toPart)"
    }

    // MARK: - Speech & String Helpers

    private static func buildSpeechSentence(snapshot: NavigationSnapshot, imminent: Bool, isStart: Bool) -> String {
        let distSpoken = formatDistanceSpoken(snapshot.distanceToTurnMeters)
        let onSpoken = cleanName(snapshot.onRoadName).map { " trên \($0)" } ?? ""
        let toSpoken = cleanName(snapshot.toRoadName).map { " ra \($0)" } ?? ""
        let turnSpoken = actionSpoken(for: snapshot.upcomingManeuver)

        var sentence: String
        if snapshot.upcomingManeuver == .arrive {
            sentence = "Đi tiếp \(distSpoken)\(onSpoken), sẽ đến \(snapshot.destinationName)."
        } else if isStart {
            sentence = "Bắt đầu dẫn đường. Đi \(distSpoken)\(onSpoken), rồi \(turnSpoken)\(toSpoken)."
        } else if imminent {
            sentence = "\(distSpoken) nữa\(onSpoken), \(turnSpoken) ngay\(toSpoken)."
        } else {
            sentence = "Đi tiếp \(distSpoken)\(onSpoken), rồi \(turnSpoken)\(toSpoken)."
        }

        if let la = snapshot.lookAheadTurn {
            let laDist = formatDistanceSpoken(la.distanceMeters)
            let laTurn = actionSpoken(for: la.maneuver)
            let laRoad = cleanName(la.roadName).map { " ra \($0)" } ?? ""
            sentence += " Sau đó \(laDist) \(laTurn)\(laRoad)."
        }
        return sentence
    }

    public static func symbol(for maneuver: ManeuverType, style: SymbolStyle) -> String {
        switch style {
        case .textOnly:
            return ""
        case .unicode:
            switch maneuver {
            case .depart, .straight, .merge: return "↑"
            case .slightRight: return "↗"
            case .right, .sharpRight: return "→"
            case .slightLeft: return "↖"
            case .left, .sharpLeft: return "←"
            case .uTurnLeft, .uTurnRight, .roundabout: return "↺"
            case .arrive: return "◎"
            }
        case .emoji:
            switch maneuver {
            case .depart, .straight, .merge: return "⬆️"
            case .slightRight: return "↗️"
            case .right, .sharpRight: return "➡️"
            case .slightLeft: return "↖️"
            case .left, .sharpLeft: return "⬅️"
            case .uTurnLeft, .uTurnRight, .roundabout: return "🔄"
            case .arrive: return "🏁"
            }
        }
    }

    /// Ultra-short uppercase label designed specifically for Huawei Band 11 Pro's narrow 286px screen.
    public static func actionUltraShort(for maneuver: ManeuverType) -> String {
        switch maneuver {
        case .depart, .straight: return "THẲNG"
        case .slightRight: return "CHẾCH PHẢI"
        case .right: return "PHẢI"
        case .sharpRight: return "GẮT PHẢI"
        case .slightLeft: return "CHẾCH TRÁI"
        case .left: return "TRÁI"
        case .sharpLeft: return "GẮT TRÁI"
        case .uTurnLeft, .uTurnRight: return "QUAY ĐẦU"
        case .roundabout(let exit):
            if let exit { return "LỐI \(exit)" }
            return "VÒNG XUYẾN"
        case .merge: return "NHẬP LÀN"
        case .arrive: return "TỚI ĐÍCH"
        }
    }

    public static func actionUppercase(for maneuver: ManeuverType) -> String {
        switch maneuver {
        case .depart, .straight: return "ĐI THẲNG"
        case .slightRight: return "CHẾCH PHẢI"
        case .right: return "QUẸO PHẢI"
        case .sharpRight: return "QUẸO GẮT PHẢI"
        case .slightLeft: return "CHẾCH TRÁI"
        case .left: return "QUẸO TRÁI"
        case .sharpLeft: return "QUẸO GẮT TRÁI"
        case .uTurnLeft, .uTurnRight: return "QUAY ĐẦU"
        case .roundabout(let exit):
            if let exit { return "RA LỐI \(exit)" }
            return "VÒNG XUYẾN"
        case .merge: return "NHẬP LÀN"
        case .arrive: return "TỚI ĐÍCH"
        }
    }

    public static func actionTitleCase(for maneuver: ManeuverType) -> String {
        switch maneuver {
        case .depart, .straight: return "Đi thẳng"
        case .slightRight: return "Chếch phải"
        case .right: return "Quẹo phải"
        case .sharpRight: return "Quẹo gắt phải"
        case .slightLeft: return "Chếch trái"
        case .left: return "Quẹo trái"
        case .sharpLeft: return "Quẹo gắt trái"
        case .uTurnLeft, .uTurnRight: return "Quay đầu"
        case .roundabout(let exit):
            if let exit { return "Ra lối \(exit)" }
            return "Vòng xuyến"
        case .merge: return "Nhập làn"
        case .arrive: return "Tới đích"
        }
    }

    public static func actionSpoken(for maneuver: ManeuverType) -> String {
        switch maneuver {
        case .depart, .straight: return "đi thẳng"
        case .slightRight: return "đi chếch sang phải"
        case .right: return "quẹo phải"
        case .sharpRight: return "quẹo gắt sang phải"
        case .slightLeft: return "đi chếch sang trái"
        case .left: return "quẹo trái"
        case .sharpLeft: return "quẹo gắt sang trái"
        case .uTurnLeft, .uTurnRight: return "quay đầu"
        case .roundabout(let exit):
            if let exit { return "vào vòng xuyến, đi ra lối thứ \(exit)" }
            return "vào vòng xuyến"
        case .merge: return "nhập làn"
        case .arrive: return "đến nơi"
        }
    }

    /// Compact distance string for Band 11 Pro screen (rounds cleanly to 10m below 1km).
    public static func formatDistanceShort(_ meters: Double) -> String {
        let clamped = max(0, meters)
        if clamped >= 1000 {
            let km = clamped / 1000.0
            if km >= 10 {
                return String(format: "%.0f km", km)
            }
            return String(format: "%.1f km", km)
        }
        let rounded: Int
        if clamped < 35 {
            rounded = max(10, Int((clamped / 5.0).rounded()) * 5)
        } else {
            rounded = Int((clamped / 10.0).rounded()) * 10
        }
        return "\(rounded)m"
    }

    public static func formatDistanceSpoken(_ meters: Double) -> String {
        let clamped = max(0, meters)
        if clamped >= 1000 {
            let km = (clamped / 100.0).rounded() / 10.0
            if km == floor(km) {
                return "\(Int(km)) kilômét"
            }
            return String(format: "%.1f kilômét", km).replacingOccurrences(of: ".", with: " phẩy ")
        }
        let rounded = max(10, Int((clamped / 10.0).rounded()) * 10)
        return "\(rounded) mét"
    }

    public static func formatMinutes(_ seconds: Double) -> String {
        let mins = max(1, Int((seconds / 60.0).rounded()))
        if mins >= 60 {
            let h = mins / 60
            let m = mins % 60
            return m == 0 ? "\(h)g" : "\(h)g \(m)p"
        }
        return "\(mins) phút"
    }

    /// Formats 24-hour arrival clock string (e.g., "08:15") from remaining travel seconds.
    public static func formatArrivalClock(
        remainingSeconds: Double,
        now: Date = Date(),
        timeZone: TimeZone = .current
    ) -> String {
        let arrivalDate = now.addingTimeInterval(max(60.0, remainingSeconds))
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_GB")
        formatter.timeZone = timeZone
        formatter.dateFormat = "HH:mm"
        return formatter.string(from: arrivalDate)
    }

    private static func cleanName(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}

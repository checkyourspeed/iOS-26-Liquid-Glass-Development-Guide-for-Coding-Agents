import SwiftUI
import SwiftData

struct HomeContentView: View {
    @Environment(\.modelContext) private var modelContext

    @Query(sort: [SortDescriptor(\FlightLog.flightDate, order: .forward)])
    private var flights: [FlightLog]

    @State private var now: Date = Date()

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {

                GlassEffectContainer(spacing: 12) {
                    LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                        StatCard(
                            title: "Total Flights",
                            value: "\(flights.count)",
                            systemImage: "airplane"
                        )
                        .frame(height: 120)

                        ClockCard(now: now)
                            .frame(height: 120)
                    }
                }

                RestCalculatorCard(lastSignOff: lastSignOffDate(), now: now)

                VStack(alignment: .leading, spacing: 12) {
                    Text("Flight Time (Out → In)")
                        .font(.system(size: 20, weight: .semibold))
                        .padding(.top, 4)

                    GlassEffectContainer(spacing: 12) {
                        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible(), spacing: 12)], spacing: 12) {
                            StatCard(title: "Today",      value: durationString(for: .today),     systemImage: "sun.max.fill")
                                .frame(height: 120)
                            StatCard(title: "This Week",  value: durationString(for: .thisWeek),  systemImage: "calendar")
                                .frame(height: 120)
                            StatCard(title: "This Month", value: durationString(for: .thisMonth), systemImage: "calendar.circle")
                                .frame(height: 120)
                        }
                    }
                }

                Spacer(minLength: 12)
            }
            .padding(.horizontal, 18)
            .padding(.bottom, 18)
        }
        .background(.regularMaterial)
        .onReceive(Timer.publish(every: 1, on: .main, in: .common).autoconnect()) { tick in
            now = tick
        }
    }

    // MARK: - Last Sign-Off

    private func lastSignOffDate() -> Date? {
        guard let lastFlight = flights.last(where: { ($0.inTime as? Int) != nil }) else { return nil }
        return reconstructInDate(lastFlight).map { $0.addingTimeInterval(15 * 60) }
    }

    private func reconstructInDate(_ flight: FlightLog) -> Date? {
        guard let inHHmm = flight.inTime as? Int else { return nil }
        var utcCal = Calendar(identifier: .gregorian)
        utcCal.timeZone = TimeZone(identifier: "UTC")!
        let inH = inHHmm / 100
        let inM = inHHmm % 100
        guard inH >= 0 && inH < 24 && inM >= 0 && inM < 60 else { return nil }
        let base = utcCal.date(from: utcCal.dateComponents([.year, .month, .day], from: flight.flightDate))!
        var inDate = utcCal.date(bySettingHour: inH, minute: inM, second: 0, of: base)!
        if let outHHmm = flight.out as? Int {
            let outMins = (outHHmm / 100) * 60 + (outHHmm % 100)
            let inMins  = inH * 60 + inM
            if inMins < outMins {
                inDate = utcCal.date(byAdding: .day, value: 1, to: inDate)!
            }
        }
        return inDate
    }

    // MARK: - Flight Time Aggregation

    private enum RangeKind { case today, thisWeek, thisMonth }

    private func durationString(for kind: RangeKind) -> String {
        let (start, end) = dateRange(for: kind, now: Date())
        let total = totalFlightDuration(from: start, to: end)
        return format(duration: total)
    }

    private func dateRange(for kind: RangeKind, now: Date) -> (Date, Date) {
        let cal = Calendar.current
        switch kind {
        case .today:
            let start = cal.startOfDay(for: now)
            return (start, cal.date(byAdding: .day, value: 1, to: start) ?? now)
        case .thisWeek:
            let comps = cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: now)
            let start = cal.date(from: comps) ?? cal.startOfDay(for: now)
            return (start, cal.date(byAdding: .day, value: 7, to: start) ?? now)
        case .thisMonth:
            let comps = cal.dateComponents([.year, .month], from: now)
            let start = cal.date(from: comps) ?? cal.startOfDay(for: now)
            return (start, cal.date(byAdding: .month, value: 1, to: start) ?? now)
        }
    }

    private func normalizedSeconds(_ any: Any) -> TimeInterval? {
        if let date    = any as? Date { return date.timeIntervalSinceReferenceDate }
        if let minutes = any as? Int  { return TimeInterval(minutes * 60) }
        return nil
    }

    private func totalFlightDuration(from start: Date, to end: Date) -> TimeInterval {
        flights
            .filter { log in
                guard log.flightDate >= start && log.flightDate < end else { return false }
                guard let outAny = log.out, let inAny = log.inTime,
                      let outSec = normalizedSeconds(outAny),
                      let inSec  = normalizedSeconds(inAny) else { return false }
                return inSec > outSec
            }
            .reduce(0) { acc, log in
                guard let outAny = log.out, let inAny = log.inTime,
                      let outSec = normalizedSeconds(outAny),
                      let inSec  = normalizedSeconds(inAny) else { return acc }
                let diff = inSec - outSec
                return diff > 0 ? acc + diff : acc
            }
    }

    private func format(duration: TimeInterval) -> String {
        guard duration > 0 else { return "0h 0m" }
        let m = Int(duration / 60)
        return "\(m / 60)h \(m % 60)m"
    }
}

// MARK: - Rest Calculator Card

private struct RestCalculatorCard: View {
    let lastSignOff: Date?
    let now: Date

    // OT inputs
    @State private var otDepartureDate: Date = Date()
    @State private var otDepartureInput: String = ""
    @State private var otArrivalDate: Date = Date()
    @State private var otArrivalInput: String = ""

    // Next assignment inputs
    @State private var nextAssignmentDate: Date = Date()
    @State private var nextAssignmentInput: String = ""

    @State private var showConflictAlert: Bool = false

    @FocusState private var focusedField: Field?
    private enum Field { case departure, arrival, nextAssignment }

    // MARK: Parsed times

    private var otDeparture: Date? { parseLocalTime(otDepartureInput, on: otDepartureDate) }
    private var otArrival: Date?   { parseLocalTime(otArrivalInput, on: otArrivalDate) }

    private var otSignOff: Date?        { otArrival.map  { $0.addingTimeInterval(15 * 60) } }
    private var nextLegalAfterOT: Date? { otSignOff.map  { $0.addingTimeInterval(30 * 3600) } }

    private var nextAssignment: Date?   { parseLocalTime(nextAssignmentInput, on: nextAssignmentDate) }

    // MARK: Rule 1 — 168-hour lookback window

    private var windowStart: Date?    { otDeparture.map { $0.addingTimeInterval(-168 * 3600) } }
    private var latestSignOff: Date?  { otDeparture.map { $0.addingTimeInterval(-30 * 3600) } }

    private enum RestStatus {
        case legal
        case tooRecent(shortfall: TimeInterval)
        case tooOld(howLongAgo: TimeInterval)
        case noData
    }

    private var restStatus: RestStatus {
        guard let signOff = lastSignOff,
              let dep = otDeparture,
              let windowStart = windowStart,
              let latestSignOff = latestSignOff else { return .noData }

        if signOff > latestSignOff {
            let shortfall = signOff.timeIntervalSince(latestSignOff)
            return .tooRecent(shortfall: shortfall)
        }

        if signOff < windowStart {
            let howLongAgo = dep.timeIntervalSince(signOff)
            return .tooOld(howLongAgo: howLongAgo)
        }

        return .legal
    }

    private var restBeforeLegal: Bool {
        if case .legal = restStatus { return true }
        return false
    }

    // MARK: Rule 2 — next assignment conflict

    private var hasConflict: Bool {
        guard let legal = nextLegalAfterOT, let assignment = nextAssignment else { return false }
        return legal > assignment
    }

    private var conflictOverrun: TimeInterval {
        guard let legal = nextLegalAfterOT, let assignment = nextAssignment else { return 0 }
        return max(0, legal.timeIntervalSince(assignment))
    }

    // MARK: Body

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            headerSection
            Divider()
            lastSignedOffSection
            Divider()
            otDepartureSection
            Divider()
            otArrivalSection
            Divider()
            nextAssignmentSection
            resultsSection
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(
            .regular.interactive(),
            in: .rect(cornerRadius: 16)
        )
        .contentShape(Rectangle())
        .onTapGesture { focusedField = nil }
        .alert("Rest Conflict", isPresented: $showConflictAlert) {
            Button("Understood", role: .cancel) { }
        } message: {
            if let nextLegal = nextLegalAfterOT, let assignment = nextAssignment {
                Text(
                    "Your 30-hour rest period does not complete until \(localFull(nextLegal)), " +
                    "which is \(shortfallString(conflictOverrun)) after your next assignment at \(localFull(assignment)). " +
                    "You will not be legal for this assignment."
                )
            }
        }
    }

    // MARK: - Body Sub-sections

    private var headerSection: some View {
        HStack(spacing: 8) {
            Image(systemName: "bed.double.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.indigo)
            Text("30-Hour Rest Calculator")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
        }
    }

    private var lastSignedOffSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("Last Signed Off", systemImage: "door.right.hand.closed")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color(uiColor: .secondaryLabel))
            Text(lastSignOff.map { localFull($0) } ?? "No flights logged yet")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(lastSignOff != nil ? Color(uiColor: .label) : Color(uiColor: .tertiaryLabel))
        }
    }

    private var otDepartureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "airplane.departure")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Text("OT Departure")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            HStack {
                Label("Date", systemImage: "calendar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                DatePicker("", selection: $otDepartureDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            HStack {
                Label("Time", systemImage: "clock")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                TimeInputField(placeholder: "HHmm", text: $otDepartureInput, isFocused: focusedField == .departure)
                    .focused($focusedField, equals: .departure)
            }
        }
    }

    private var otArrivalSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "airplane.arrival")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Text("OT Arrival")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            HStack {
                Label("Date", systemImage: "calendar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                DatePicker("", selection: $otArrivalDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            HStack {
                Label("Time", systemImage: "clock")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                TimeInputField(placeholder: "HHmm", text: $otArrivalInput, isFocused: focusedField == .arrival)
                    .focused($focusedField, equals: .arrival)
            }
        }
    }

    private var nextAssignmentSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "briefcase.fill")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hasConflict ? .red : Color(uiColor: .secondaryLabel))
                Text("Next Assignment At")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(hasConflict ? .red : Color(uiColor: .secondaryLabel))
            }
            HStack {
                Label("Date", systemImage: "calendar")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                DatePicker("", selection: $nextAssignmentDate, displayedComponents: .date)
                    .labelsHidden()
                    .datePickerStyle(.compact)
            }
            HStack {
                Label("Time", systemImage: "clock")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
                Spacer()
                TimeInputField(
                    placeholder: "HHmm",
                    text: $nextAssignmentInput,
                    isFocused: focusedField == .nextAssignment,
                    highlightColor: hasConflict ? .red : .indigo
                )
                .focused($focusedField, equals: .nextAssignment)
            }
        }
    }

    @ViewBuilder
    private var resultsSection: some View {
        if otDeparture != nil || otArrival != nil {
            Divider()
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 12) {
                lookbackBlock
                arrivalBlock
            }
            .padding(.top, 2)
        }
    }

    private var restStatusPresentation: (icon: String, color: Color, message: String) {
        switch restStatus {
        case .legal:
            return ("checkmark.seal.fill", .green, "LEGAL")
        case .tooRecent(let shortfall):
            return ("xmark.seal.fill", .red, "Only \(shortfallString(30 * 3600 - shortfall)) of rest (need 30h)")
        case .tooOld(let howLongAgo):
            return ("xmark.seal.fill", .red, "Rest was \(shortfallString(howLongAgo - 168 * 3600)) before the 168h window")
        case .noData:
            return ("questionmark.circle.fill", .gray, "No data")
        }
    }

    @ViewBuilder
    private var lookbackBlock: some View {
        if let dep = otDeparture, let windowStart = windowStart, let latestSignOff = latestSignOff {
            let status = restStatusPresentation
            ResultBlock(
                icon: status.icon,
                iconColor: status.color,
                title: "168-Hour Lookback Window",
                rows: [
                    ResultRow(label: "OT departs",           value: localFull(dep),                           valueColor: .primary),
                    ResultRow(label: "168h window starts",   value: localFull(windowStart),                   valueColor: .primary),
                    ResultRow(label: "Latest sign-off time", value: localFull(latestSignOff),                 valueColor: .primary),
                    ResultRow(label: "Your sign-off",        value: lastSignOff.map { localFull($0) } ?? "—", valueColor: .primary),
                    ResultRow(label: "Status",               value: status.message,                           valueColor: status.color),
                ]
            )
        }
    }

    @ViewBuilder
    private var arrivalBlock: some View {
        if let arr = otArrival, let signOff = otSignOff, let nextLegal = nextLegalAfterOT {
            let conflictRows: [ResultRow] = hasConflict && nextAssignment != nil ? [
                ResultRow(label: "Next assignment", value: localFull(nextAssignment!), valueColor: .primary),
                ResultRow(label: "Conflict", value: "\(shortfallString(conflictOverrun)) past assignment", valueColor: .red),
            ] : []

            ResultBlock(
                icon: hasConflict ? "exclamationmark.triangle.fill" : "flag.checkered",
                iconColor: hasConflict ? .red : .indigo,
                title: "30h After OT Arrival",
                rows: [
                    ResultRow(label: "OT arrives",       value: localFull(arr),      valueColor: .primary),
                    ResultRow(label: "Sign-off (IN+15)", value: localFull(signOff),  valueColor: .primary),
                    ResultRow(label: "Next legal",       value: localFull(nextLegal), valueColor: hasConflict ? .red : .indigo),
                ] + conflictRows
            )
            .onChange(of: hasConflict) { _, isConflict in
                if isConflict { showConflictAlert = true }
            }
        }
    }

    // MARK: - Helpers

    private func parseLocalTime(_ input: String, on base: Date) -> Date? {
        let digits = input.filter { $0.isNumber }
        guard digits.count == 4 else { return nil }
        let h = Int(digits.prefix(2))!
        let m = Int(digits.suffix(2))!
        guard h >= 0 && h < 24 && m >= 0 && m < 60 else { return nil }
        var cal = Calendar.current
        cal.timeZone = TimeZone.current
        return cal.date(bySettingHour: h, minute: m, second: 0, of: base)
    }

    private func localFull(_ date: Date) -> String {
        let f = DateFormatter()
        f.timeZone = .current
        f.dateFormat = "MMM d, HH:mm zzz"
        return f.string(from: date)
    }

    private func shortfallString(_ interval: TimeInterval) -> String {
        let totalMins = Int(interval / 60)
        let h = totalMins / 60
        let m = totalMins % 60
        return h > 0 ? "\(h)h \(m)m" : "\(m)m"
    }
}

// MARK: - Sub-components

private struct TimeInputField: View {
    let placeholder: String
    @Binding var text: String
    let isFocused: Bool
    var highlightColor: Color = .indigo

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.system(size: 17, weight: .semibold, design: .monospaced))
            .frame(width: 80)
            .padding(.vertical, 7)
            .padding(.horizontal, 10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .systemGray6))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isFocused ? highlightColor : Color.clear, lineWidth: 1.5)
            )
            .onChange(of: text) { _, new in
                let digits = new.filter { $0.isNumber }
                text = String(digits.prefix(4))
            }
    }
}

private struct ResultBlock: View {
    let icon: String
    let iconColor: Color
    let title: String
    let rows: [ResultRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(iconColor)
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            VStack(alignment: .leading, spacing: 5) {
                ForEach(rows) { row in
                    HStack(alignment: .top) {
                        Text(row.label)
                            .font(.system(size: 13))
                            .foregroundStyle(Color(uiColor: .secondaryLabel))
                            .frame(minWidth: 130, alignment: .leading)
                        Text(row.value)
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(row.valueColor)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            .padding(10)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color(uiColor: .systemGray6))
            )
        }
    }
}

private struct ResultRow: Identifiable {
    let id = UUID()
    let label: String
    let value: String
    let valueColor: Color
}

// MARK: - Stat Card

private struct StatCard: View {
    let title: String
    let value: String
    let systemImage: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: systemImage)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.blue)
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            Text(value)
                .font(.system(size: 24, weight: .bold))
                .foregroundStyle(Color(uiColor: .label))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(in: .rect(cornerRadius: 16))
    }
}

// MARK: - Clock Card

private struct ClockCard: View {
    let now: Date

    private var utcString: String {
        let f = DateFormatter()
        f.timeZone = TimeZone(secondsFromGMT: 0)
        f.dateFormat = "HH:mm:ss 'UTC'"
        return f.string(from: now)
    }

    private var localString: String {
        let f = DateFormatter()
        f.timeZone = .current
        f.dateFormat = "HH:mm:ss zzz"
        return f.string(from: now)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "clock")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.orange)
                Text("Clocks")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color(uiColor: .secondaryLabel))
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(localString)
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(Color(uiColor: .label))
                Text(utcString)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.blue)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassEffect(in: .rect(cornerRadius: 16))
    }
}

import Foundation

// Free time in the working days ahead, from your calendars (Meetings.busy):
// what an agent's calendar_free tool reads.

enum FreeSlots {
    /// When you work and how long a slot is: minutes from midnight, and
    /// the days (Calendar's weekdays, 1 Sunday); nil days, the Mac's own
    /// weekend left out (Saturday and Sunday, or Friday and Saturday).
    struct Hours: Equatable {
        var start = 9 * 60
        var end = 18 * 60
        var length = 30
        var days: Set<Int>? = nil
    }

    /// How many working days ahead the slots reach.
    static let reach = 5

    /// Every free slot of the working days from now on, `days` of them
    /// that still have room: from the start of working hours a slot's
    /// length at a time, by the wall clock (a change of time moves no
    /// slot), none begun already, none that touches what is busy.
    static func free(busy: [BusyTime], from now: Date, hours: Hours = Hours(), days: Int = FreeSlots.reach,
                     calendar: Calendar = .current) -> [DateInterval] {
        let length = TimeInterval(max(5, hours.length) * 60)
        var out: [DateInterval] = []
        var counted = 0
        var day = calendar.startOfDay(for: now)
        for _ in 0..<60 where counted < days {
            defer { day = calendar.date(byAdding: .day, value: 1, to: day).map { calendar.startOfDay(for: $0) } ?? day.addingTimeInterval(86_400) }
            let working = hours.days.map { $0.contains(calendar.component(.weekday, from: day)) } ?? !calendar.isDateInWeekend(day)
            guard working,
                  let open = calendar.date(bySettingHour: hours.start / 60, minute: hours.start % 60, second: 0, of: day),
                  let close = hours.end >= 24 * 60 ? calendar.date(byAdding: .day, value: 1, to: day)
                      : calendar.date(bySettingHour: hours.end / 60, minute: hours.end % 60, second: 0, of: day)
            else { continue }
            // A day whose working hours are over isn't one of them.
            guard close.addingTimeInterval(-length) > now else { continue }
            counted += 1
            var at = open
            while at.addingTimeInterval(length) <= close {
                let slot = DateInterval(start: at, duration: length)
                if at > now, !busy.contains(where: { $0.start < slot.end && $0.end > slot.start && $0.end > $0.start }) {
                    out.append(slot)
                }
                at = at.addingTimeInterval(length)
            }
        }
        return out
    }

    /// Slots that touch said as one.
    static func merged(_ slots: [DateInterval]) -> [DateInterval] {
        var out: [DateInterval] = []
        for slot in slots.sorted(by: { $0.start < $1.start }) {
            if let last = out.last, slot.start <= last.end {
                out[out.count - 1] = DateInterval(start: last.start, end: max(last.end, slot.end))
            } else {
                out.append(slot)
            }
        }
        return out
    }
}

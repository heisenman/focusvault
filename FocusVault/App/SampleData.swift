import Foundation
import SwiftData
import FocusVaultCore

/// Sample content for previews and the optional "Add sample data" action in Settings.
@MainActor
enum SampleData {
    static func insert(into env: AppEnvironment) {
        let ctx = env.context
        let work = Project(name: "Lab Upgrade", icon: "wrench.and.screwdriver", colorHex: "#5B84B1")
        ctx.insert(work)
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let svc = env.tasks
        svc.create(title: "Fix failing calibration script", classification: Classification(quadrant: .doFirst),
                   dueDate: cal.date(byAdding: .hour, value: 17, to: today), hasDueTime: true, project: work)
        svc.create(title: "Reply to vendor about scope quote", classification: Classification(quadrant: .doFirst), dueDate: today)
        svc.create(title: "Write SCPI command reference", classification: Classification(quadrant: .schedule),
                   dueDate: cal.date(byAdding: .day, value: 5, to: today), project: work)
        svc.create(title: "Plan quarterly goals", classification: Classification(quadrant: .schedule))
        svc.create(title: "Weekly review", classification: Classification(quadrant: .schedule))
        svc.create(title: "Book conference room", classification: Classification(quadrant: .delegate),
                   dueDate: cal.date(byAdding: .day, value: 1, to: today))
        svc.create(title: "Answer non-urgent survey", classification: Classification(quadrant: .eliminate))
        svc.create(title: "Look into new label printer")
        let parent = svc.create(title: "Order replacement probes", classification: Classification(quadrant: .delegate), project: work)
        svc.create(title: "Get part numbers", parent: parent)
        svc.create(title: "Request approval", parent: parent)
        try? ctx.save()
    }
}

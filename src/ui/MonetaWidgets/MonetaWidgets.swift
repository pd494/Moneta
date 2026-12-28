import SwiftUI
import WidgetKit

@main
struct MonetaWidgets: WidgetBundle {
    var body: some Widget {
        NextEventWidget()
        TodayWidget()
        TodosWidget()
        LiveEventWidget()
    }
}

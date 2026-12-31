import SwiftUI

struct MainContentView: View {
    // 受け渡すだけなので見張らない（見張ると、変化のたびに全体を描き直す）
    let pomodoroTimer: PomodoroTimer
    let taskListViewModel: TaskListViewModel
    let dayPlanner: DayPlanner

    var body: some View {
        FocusedMainView(
            timer: pomodoroTimer,
            taskListVM: taskListViewModel,
            planner: dayPlanner
        )
    }
}

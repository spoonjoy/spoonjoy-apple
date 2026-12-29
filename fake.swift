import SwiftUI
struct Meal: Identifiable { let id = UUID(); var title: String; var day: Date; var type: String; var serves: Int }
struct Sheet: View {
    @Environment(\.dismiss) var dismiss
    @State var kind = "Recipe"; @State var title = ""; @State var day = Date(); @State var type = "Dinner"; @State var serves = 4
    @State var picked = false
    var save: (Meal) -> Void
    var body: some View {
        NavigationStack {
            Form {
                Picker("What", selection: $kind) { Text("Recipe").tag("Recipe"); Text("Note").tag("Note") }.pickerStyle(.segmented)
                if kind == "Note" { TextField("Title", text: $title).accessibilityIdentifier("plan.note.title") }
                else { Button { picked = true; title = "Bean Stew" } label: { VStack { Text("Quokkaplan Bean Stew"); Text("Serves 4") }.accessibilityElement(children: .combine) }.buttonStyle(.plain).accessibilityIdentifier("plan.pickRecipe") }
                DatePicker("Day", selection: $day, displayedComponents: .date).accessibilityIdentifier("plan.day")
                Picker("Meal", selection: $type) { ForEach(["Breakfast", "Lunch", "Dinner"], id: \.self) { Text($0).tag($0) } }.accessibilityIdentifier("plan.mealType")
                Stepper { Text("Serves \(serves)") } onIncrement: { serves += 1 } onDecrement: { serves -= 1 }.accessibilityIdentifier("plan.serves")
            }.formStyle(.grouped)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Plan it") { save(Meal(title: title, day: day, type: type, serves: serves)); dismiss() }.accessibilityIdentifier("plan.save") } }
        }.frame(minWidth: 460, minHeight: 520)
    }
}
@main struct Fake: App {
    @State var meals: [Meal] = []; @State var open = false; @State var row: String? = "Kitchen"; @State var asking = false
    var body: some Scene { WindowGroup { NavigationSplitView { List(selection: $row) { ForEach(["Kitchen", "Plan"], id: \.self) { Label($0, systemImage: "calendar").tag($0) } } } detail: {
        ScrollView { VStack(alignment: .leading) {
            Text("page: \(row ?? "none")")
            ForEach(meals) { m in HStack {
                Button { } label: { VStack { Text(m.type); Text(m.title); Text("Serves \(m.serves) on \(m.day.formatted(date: .numeric, time: .omitted))") }.accessibilityElement(children: .combine).accessibilityIdentifier("plan.meal") }.buttonStyle(.plain)
                Menu { Button("Move") { open = true }; Button("Remove", role: .destructive) { asking = true } } label: { Image(systemName: "ellipsis").frame(width: 44, height: 44) }.menuStyle(.button).buttonStyle(.plain).menuIndicator(.hidden).fixedSize().accessibilityLabel("More for \(m.title)").accessibilityIdentifier("plan.meal.more")
            } }
            Button("Plan a meal") { open = true }.buttonStyle(.plain).accessibilityIdentifier("plan.add")
        }.padding() }
        .confirmationDialog("Remove it?", isPresented: $asking) { Button("Remove", role: .destructive) { meals = [] } }
        .sheet(isPresented: $open) { Sheet { meals.append($0) } } } } }
}

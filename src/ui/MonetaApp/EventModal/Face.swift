import SwiftUI

struct Face: View {
    let guest: EventForm.Guest
    let size: CGFloat

    var body: some View {
        Group {
            if let image = contactBook.faces[email] {
                Image(uiImage: image).resizable().scaledToFill()
            } else if let url = contactBook.photos[email] {
                AsyncImage(url: url) { image in image.resizable().scaledToFill() } placeholder: { initials }
            } else {
                initials
            }
        }
        .frame(width: size, height: size)
        .clipShape(.circle)
        .task(id: email) { contactBook.photo(for: email) }
        .hotReload()
    }

    private var email: String { guest.email }

    private var initials: some View {
        Text(EventForm.Guest(email: email, name: contactBook.name(of: guest)).initials)
            .font(.allo(size * 0.45, weight: 600))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(fill)
    }

    private var fill: Color {
        let colors = EventForm.colors
        return Color(colors[guest.email.unicodeScalars.reduce(0) { $0 + Int($1.value) } % colors.count].hex)
    }
}

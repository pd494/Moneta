import SwiftUI

struct Face: View {
    let guest: EventForm.Guest
    let size: CGFloat
    var tone: Tone?

    var body: some View {
        Group {
            if let image = contactBook.portrait(for: email) ?? contactBook.faces[email] {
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
        let initials = EventForm.Guest(email: email, name: contactBook.name(of: guest)).initials
        return Text(initials)
            .font(.allo(size * (initials.count > 1 ? 0.36 : 0.45), weight: 600))
            .foregroundStyle(tone?.onFaint ?? Color.chipInk)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(tone?.faint ?? Color.chipFill)
    }
}

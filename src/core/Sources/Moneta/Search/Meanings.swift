import NaturalLanguage
import Synchronization

struct Meanings: Sendable {
    static let english: Meanings = {
        let embedding = Mutex(NLEmbedding.wordEmbedding(for: .english))
        return Meanings { word in
            embedding.withLock { $0?.contains(word) } ?? true
        } near: { word in
            embedding.withLock { $0?.neighbors(for: word, maximumCount: 25, distanceType: .cosine).filter { $0.1 < 0.85 }.map(\.0) } ?? []
        }
    }()

    let knows: @Sendable (String) -> Bool
    let near: @Sendable (String) -> [String]

    private static let groups: [Set<String>] = [
        "meeting meetup mtg sync standup catchup checkin huddle",
        "call phone facetime zoom",
        "appointment appt booking reservation",
        "doctor dr physician gp clinic checkup physical",
        "dentist dental teeth tooth orthodontist hygienist",
        "therapy therapist counseling counselling counselor psychologist",
        "physio physiotherapy physiotherapist pt rehab chiropractor",
        "eye optometrist optician ophthalmologist glasses",
        "vet veterinarian veterinary",
        "medicine medication meds pill prescription pharmacy refill",
        "vaccine vaccination shot jab booster",
        "workout gym exercise training fitness crossfit pilates yoga",
        "run running jog jogging marathon",
        "swim swimming pool",
        "bike biking cycling cycle bicycle ride",
        "hike hiking trail trek",
        "football soccer match game",
        "flight plane fly flying airport airline",
        "trip travel vacation holiday getaway pto",
        "hotel airbnb accommodation lodging",
        "train railway amtrak rail",
        "taxi cab uber lyft",
        "car auto vehicle mechanic",
        "breakfast brunch",
        "dinner supper restaurant",
        "coffee cafe espresso latte",
        "drinks bar beer wine cocktail pub",
        "grocery groceries supermarket shopping",
        "birthday bday",
        "party celebration celebrate",
        "wedding marriage",
        "haircut barber hair hairdresser salon",
        "movie film cinema theater theatre",
        "concert gig show",
        "interview screening recruiter candidate",
        "presentation demo pitch slides deck",
        "review retro retrospective feedback",
        "deadline due submission",
        "class lecture lesson course seminar",
        "exam test midterm quiz final",
        "homework assignment essay",
        "school kindergarten daycare nursery",
        "bill invoice payment pay",
        "tax taxes irs accountant",
        "bank banking mortgage loan",
        "rent lease landlord",
        "lawyer attorney solicitor legal",
        "repair fix plumber electrician handyman",
        "clean cleaning cleaner laundry",
        "package parcel delivery shipment",
        "mom mum mother mama",
        "dad father papa",
        "buy purchase order",
        "email mail reply message",
    ].map { Set($0.split(separator: " ").map { singular(String($0)) }) }

    static func similar(to word: String, unfinished: Bool = false) -> Set<String> {
        let word = singular(word)
        return groups.filter { $0.contains(word) || unfinished && word.count > 3 && $0.contains { $0.hasPrefix(word) } }.reduce(into: []) { $0.formUnion($1) }
    }

    static func singular(_ word: String) -> String {
        word.count > 3 && word.hasSuffix("s") && !word.hasSuffix("ss") ? String(word.dropLast()) : word
    }
}

import SwiftUI

// MARK: - PlaceCategoryIcon
struct PlaceCategoryIcon: View {
    var category: String
    var size: CGFloat = 36

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(categoryColor(for: category))
            .frame(width: size, height: size)
            .overlay(
                Image(systemName: categorySymbol(for: category))
                    .font(.system(size: size * 0.44, weight: .semibold))
                    .foregroundStyle(.white)
            )
    }

    // MARK: Static accessors (for callers that don't need a full View)
    static func color(for category: String) -> Color {
        PlaceCategoryIcon(category: category).categoryColor(for: category)
    }

    static func symbol(for category: String) -> String {
        PlaceCategoryIcon(category: category).categorySymbol(for: category)
    }

    // MARK: - Internal fuzzy resolver
    // Google Places returns varied type strings (grocery_store, grocery_or_supermarket, etc.)
    // We normalize to a canonical key using substring matching.
    private func canonical(_ raw: String) -> String {
        let c = raw.lowercased()
        if c.contains("grocery") || c.contains("supermarket") || c.contains("publix") ||
           c.contains("kroger") || c.contains("whole_foods") || c.contains("whole foods") { return "grocery" }
        if c.contains("gas_station") || c.contains("fuel") || c.contains("petrol") ||
           c.contains("chevron") || c.contains("shell") || c.contains("bp") ||
           c.contains("exxon") || c.contains("mobil") { return "gas" }
        if c.contains("restaurant") || c.contains("food") || c.contains("meal") ||
           c.contains("dining")  { return "restaurant" }
        if c.contains("cafe") || c.contains("coffee") || c.contains("starbucks") { return "cafe" }
        if c.contains("bakery") { return "bakery" }
        if c.contains("bar") || c.contains("night_club") || c.contains("nightclub") { return "bar" }
        if c.contains("fast_food") || c.contains("fastfood") { return "fastfood" }
        if c.contains("pharmacy") || c.contains("drugstore") || c.contains("cvs") ||
           c.contains("walgreens") { return "pharmacy" }
        if c.contains("hospital") || c.contains("medical") || c.contains("urgent_care") ||
           c.contains("clinic") { return "hospital" }
        if c.contains("doctor") || c.contains("physician") { return "doctor" }
        if c.contains("dentist") { return "dentist" }
        if c.contains("bank") || c.contains("chase") || c.contains("wells_fargo") { return "bank" }
        if c.contains("atm") { return "atm" }
        if c.contains("finance") || c.contains("insurance") { return "finance" }
        if c.contains("shopping_mall") || c.contains("mall") { return "mall" }
        if c.contains("clothing") || c.contains("apparel") { return "clothing" }
        if c.contains("convenience") { return "convenience" }
        if c.contains("store") || c.contains("shop") { return "store" }
        if c.contains("park") || c.contains("natural") { return "park" }
        if c.contains("beach") { return "beach" }
        if c.contains("campground") || c.contains("campsite") { return "campground" }
        if c.contains("restroom") || c.contains("toilet") { return "restroom" }
        if c.contains("subway_station") || c.contains("metro") { return "subway" }
        if c.contains("bus_station") || c.contains("bus_stop") { return "bus" }
        if c.contains("train_station") || c.contains("rail") { return "train" }
        if c.contains("transit") { return "transit" }
        if c.contains("airport") || c.contains("airline") { return "airport" }
        if c.contains("car_rental") || c.contains("rental_car") { return "car_rental" }
        if c.contains("ev_charger") || c.contains("charging") { return "ev_charger" }
        if c.contains("parking") { return "parking" }
        if c.contains("hotel") || c.contains("lodging") || c.contains("motel") ||
           c.contains("inn") || c.contains("resort") { return "hotel" }
        if c.contains("gym") || c.contains("fitness") || c.contains("workout") { return "gym" }
        if c.contains("stadium") || c.contains("arena") || c.contains("sports") { return "stadium" }
        if c.contains("marina") { return "marina" }
        if c.contains("museum") { return "museum" }
        if c.contains("art_gallery") || c.contains("gallery") { return "gallery" }
        if c.contains("tourist") || c.contains("attraction") || c.contains("landmark") ||
           c.contains("aquarium") || c.contains("zoo") || c.contains("amusement") { return "attraction" }
        if c.contains("university") || c.contains("college") { return "university" }
        if c.contains("school") || c.contains("elementary") || c.contains("high_school") { return "school" }
        if c.contains("library") { return "library" }
        if c.contains("church") || c.contains("mosque") || c.contains("temple") ||
           c.contains("religious") || c.contains("place_of_worship") { return "religious" }
        if c.contains("post_office") || c.contains("postal") { return "post" }
        if c.contains("fire_station") { return "fire_station" }
        if c.contains("police") { return "police" }
        if c.contains("city_hall") || c.contains("government") { return "government" }
        if c.contains("spa") { return "spa" }
        if c.contains("beauty") || c.contains("salon") || c.contains("hair") { return "beauty" }
        if c.contains("laundry") || c.contains("laundromat") { return "laundry" }
        if c.contains("movie") || c.contains("cinema") || c.contains("theater") ||
           c.contains("theatre") { return "cinema" }
        return "default"
    }

    // MARK: Color mapping
    func categoryColor(for category: String) -> Color {
        switch canonical(category) {
        case "restaurant", "fastfood": return Color(red: 0.96, green: 0.48, blue: 0.15)
        case "cafe":                    return Color(red: 0.55, green: 0.35, blue: 0.18)
        case "bakery":                  return Color(red: 0.90, green: 0.55, blue: 0.20)
        case "bar":                     return Color(red: 0.60, green: 0.20, blue: 0.60)
        case "gas":                     return Color(red: 0.95, green: 0.62, blue: 0.08)
        case "grocery", "convenience",
             "store":                   return Color(red: 0.25, green: 0.72, blue: 0.50)
        case "mall", "clothing":        return Color(red: 0.56, green: 0.32, blue: 0.85)
        case "pharmacy":                return Color(red: 0.91, green: 0.26, blue: 0.21)
        case "hospital", "doctor",
             "dentist":                 return Color(red: 0.91, green: 0.26, blue: 0.21)
        case "bank":                    return Color(red: 0.20, green: 0.47, blue: 0.87)
        case "atm", "finance":          return Color(red: 0.20, green: 0.47, blue: 0.87)
        case "park", "campground":      return Color(red: 0.30, green: 0.69, blue: 0.31)
        case "beach", "marina":         return Color(red: 0.20, green: 0.55, blue: 0.78)
        case "restroom":                return Color(red: 0.42, green: 0.50, blue: 0.58)
        case "subway", "bus", "train",
             "transit":                 return Color(red: 0.38, green: 0.45, blue: 0.97)
        case "airport":                 return Color(red: 0.18, green: 0.40, blue: 0.85)
        case "parking", "car_rental",
             "ev_charger":              return Color(red: 0.24, green: 0.49, blue: 0.83)
        case "hotel":                   return Color(red: 0.56, green: 0.32, blue: 0.85)
        case "gym", "stadium":          return Color(red: 0.91, green: 0.35, blue: 0.35)
        case "museum", "gallery",
             "attraction":              return Color(red: 0.68, green: 0.32, blue: 0.87)
        case "university", "school",
             "library":                 return Color(red: 0.97, green: 0.72, blue: 0.10)
        case "religious":               return Color(red: 0.72, green: 0.55, blue: 0.35)
        case "government", "post",
             "police", "fire_station":  return Color(red: 0.40, green: 0.52, blue: 0.70)
        case "beauty", "spa",
             "laundry":                 return Color(red: 0.92, green: 0.47, blue: 0.62)
        case "cinema":                  return Color(red: 0.25, green: 0.25, blue: 0.70)
        default:                        return Color(red: 0.40, green: 0.47, blue: 0.56)
        }
    }

    // MARK: Symbol mapping
    func categorySymbol(for category: String) -> String {
        let key = canonical(category)

        // iOS 17+ enhanced symbols
        if #available(iOS 17, *) {
            if key == "fastfood" { return "takeoutbag.and.cup.and.straw.fill" }
        }

        switch key {
        case "restaurant":   return "fork.knife"
        case "fastfood":     return "bag.fill"           // pre-iOS 17 fallback
        case "cafe":         return "cup.and.saucer.fill"
        case "bakery":       return "birthday.cake"
        case "bar":          return "wineglass.fill"
        case "gas":          return "fuelpump.fill"
        case "grocery":      return "cart.fill"
        case "convenience":  return "storefront.fill"
        case "store":        return "bag.fill"
        case "mall":         return "building.2.fill"
        case "clothing":     return "tshirt.fill"
        case "pharmacy":     return "cross.fill"
        case "hospital":     return "cross.circle.fill"
        case "doctor":       return "stethoscope"
        case "dentist":      return "tooth"
        case "bank":         return "building.columns.fill"
        case "atm":          return "creditcard.fill"
        case "finance":      return "dollarsign.circle.fill"
        case "park":         return "leaf.fill"
        case "campground":   return "tent.fill"
        case "beach":        return "beach.umbrella.fill"
        case "restroom":     return "figure.stand"
        case "subway":       return "tram.circle.fill"
        case "bus":          return "bus.fill"
        case "train":        return "train.side.front.car"
        case "transit":      return "tram.fill"
        case "airport":      return "airplane.departure"
        case "car_rental":   return "car.fill"
        case "ev_charger":   return "bolt.car.fill"
        case "parking":      return "p.circle.fill"
        case "hotel":        return "bed.double.fill"
        case "gym":          return "dumbbell.fill"
        case "stadium":      return "sportscourt.fill"
        case "marina":       return "sailboat.fill"
        case "museum":       return "photo.artframe"
        case "gallery":      return "photo.artframe"
        case "attraction":   return "ticket.fill"
        case "university":   return "graduationcap.fill"
        case "school":       return "graduationcap.fill"
        case "library":      return "books.vertical.fill"
        case "religious":    return "building.columns"
        case "government",
             "post":         return "building.2.fill"
        case "police":       return "shield.fill"
        case "fire_station": return "flame.fill"
        case "beauty":       return "scissors"
        case "spa":          return "sparkles"
        case "laundry":      return "washer.fill"
        case "cinema":       return "film.fill"
        default:             return "mappin.circle.fill"
        }
    }
}

#Preview {
    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 5), spacing: 12) {
        ForEach([
            "food", "coffee", "gas_station", "grocery_or_supermarket", "pharmacy",
            "bank", "park", "transit_station", "hotel", "gym",
            "museum", "school", "parking", "hospital", "shopping"
        ], id: \.self) { cat in
            VStack(spacing: 4) {
                PlaceCategoryIcon(category: cat, size: 44)
                Text(cat).font(.system(size: 8))
            }
        }
    }
    .padding()
}

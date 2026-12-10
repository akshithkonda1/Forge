import Foundation

/// Curated treats for Life → Treats. Hand-written, unlike the generated mains:
/// a dessert is a recipe, not a protein × carb × vegetable combination.
///
/// Macros come from `Pantry` like every other meal, and diet tags come from the
/// same `HomeCookedMeals.derivedTags` rules, so a treat can't claim "high
/// protein" or "vegan" that its ingredients don't support.
enum HomeTreats {

    static let all: [HomeMeal] = [
        treat(
            "yogurt-bark", "Frozen Yogurt Berry Bark",
            cuisine: .american, method: .noBake, minutes: 10, servings: 4,
            [(Pantry.greekYogurt, 400), (Pantry.berries, 150), (Pantry.honey, 24), (Pantry.darkChocolate, 30)],
            steps: [
                "Line a small tray with parchment.",
                "Stir the honey into the Greek yogurt and spread it about 1 cm thick.",
                "Scatter the berries over the top and press them in lightly.",
                "Melt the dark chocolate in short microwave bursts and drizzle it over.",
                "Freeze at least 2 hours, then break into pieces. It keeps a month in the freezer.",
            ]
        ),
        treat(
            "protein-mug-cake", "Chocolate Protein Mug Cake",
            cuisine: .american, method: .bake, minutes: 5, servings: 1,
            [(Pantry.wheyProtein, 30), (Pantry.cocoaPowder, 10), (Pantry.rolledOats, 20),
             (Pantry.eggs, 50), (Pantry.almondMilk, 60), (Pantry.maple, 12)],
            steps: [
                "Blitz the oats into a rough flour, or leave them whole for a chewier cake.",
                "Whisk the oats, protein powder and cocoa together in a large mug.",
                "Beat in the egg, almond milk and maple syrup until there are no dry pockets.",
                "Microwave 60–90 seconds, until just set in the middle. Overcooked, it turns rubbery.",
                "Let it rest a minute before eating.",
            ]
        ),
        treat(
            "nice-cream", "Peanut Butter Banana Nice Cream",
            cuisine: .american, method: .noBake, minutes: 5, servings: 2,
            [(Pantry.banana, 240), (Pantry.peanutButter, 32), (Pantry.cocoaPowder, 8), (Pantry.almondMilk, 60)],
            steps: [
                "Slice ripe bananas and freeze them overnight on a tray.",
                "Blend the frozen banana with a splash of almond milk until smooth and creamy.",
                "Add the peanut butter and cocoa and blend a few seconds more.",
                "Eat it straight away as soft-serve, or freeze 30 minutes to scoop.",
            ]
        ),
        treat(
            "chia-pudding", "Chocolate Chia Pudding",
            cuisine: .american, method: .noBake, minutes: 5, servings: 2,
            [(Pantry.chiaSeeds, 48), (Pantry.almondMilk, 360), (Pantry.cocoaPowder, 12),
             (Pantry.maple, 24), (Pantry.berries, 100)],
            steps: [
                "Whisk the cocoa and maple syrup into the almond milk until no lumps remain.",
                "Stir in the chia seeds, wait 5 minutes, then stir again so they don't clump.",
                "Cover and chill at least 2 hours, or overnight.",
                "Top with the berries to serve.",
            ]
        ),
        treat(
            "baked-apples", "Cinnamon Baked Apples with Oat Crumble",
            cuisine: .american, method: .bake, minutes: 35, servings: 2,
            [(Pantry.apple, 360), (Pantry.rolledOats, 40), (Pantry.butter, 14),
             (Pantry.maple, 24), (Pantry.almonds, 15), (Pantry.cinnamon, 2)],
            steps: [
                "Heat the oven to 190 °C / 375 °F.",
                "Core the apples, halve them and set them cut-side up in a small baking dish.",
                "Rub the butter into the oats, chopped almonds, cinnamon and half the maple syrup until it clumps.",
                "Pile the crumble on the apples and drizzle with the rest of the maple.",
                "Bake 25–30 minutes, until the apples are tender and the crumble is golden.",
            ]
        ),
        treat(
            "chocolate-strawberries", "Dark Chocolate–Dipped Strawberries",
            cuisine: .french, method: .noBake, minutes: 15, servings: 2,
            [(Pantry.strawberries, 300), (Pantry.darkChocolate, 50)],
            steps: [
                "Wash the strawberries and dry them completely. Any water makes the chocolate seize.",
                "Melt the chocolate in 20-second microwave bursts, stirring between each.",
                "Dip each berry two-thirds of the way and let the excess drip off.",
                "Set them on parchment and chill 10 minutes, until the chocolate snaps.",
            ]
        ),
        treat(
            "grilled-peaches", "Honey-Grilled Peaches with Yogurt",
            cuisine: .mediterranean, method: .grill, minutes: 15, servings: 2,
            [(Pantry.peach, 300), (Pantry.greekYogurt, 200), (Pantry.honey, 24), (Pantry.almonds, 15)],
            steps: [
                "Heat a grill or grill pan to medium-high.",
                "Halve and pit the peaches and brush the cut sides with a little of the honey.",
                "Grill cut-side down 3–4 minutes, until marked and starting to soften.",
                "Spoon the yogurt into two bowls, add the warm peaches, and finish with the rest of the honey and the almonds.",
            ]
        ),
        treat(
            "lava-cakes", "Molten Chocolate Lava Cakes",
            cuisine: .french, method: .bake, minutes: 25, servings: 2,
            [(Pantry.darkChocolate, 60), (Pantry.butter, 40), (Pantry.eggs, 100),
             (Pantry.sugar, 30), (Pantry.flour, 16)],
            steps: [
                "Heat the oven to 220 °C / 425 °F. Butter two ramekins and dust them with flour.",
                "Melt the chocolate and butter together and let it cool for a minute.",
                "Whisk the eggs and sugar until pale and thick, then fold in the chocolate.",
                "Fold in the flour until just combined and divide between the ramekins.",
                "Bake 10–12 minutes, until the edges are set and the centres still wobble. Rest a minute, then turn out.",
            ]
        ),
        treat(
            "cheesecake-cups", "Cottage Cheese Cheesecake Cups",
            cuisine: .american, method: .noBake, minutes: 10, servings: 2,
            [(Pantry.cottageCheese, 300), (Pantry.honey, 24), (Pantry.berries, 140),
             (Pantry.rolledOats, 30), (Pantry.cinnamon, 2)],
            steps: [
                "Blend the cottage cheese with the honey until completely smooth, about a minute.",
                "Toast the oats with the cinnamon in a dry pan for 3 minutes, until fragrant.",
                "Layer the oats, the cheesecake cream and the berries in two glasses.",
                "Chill 15 minutes if you can wait.",
            ]
        ),
        treat(
            "banana-oat-cookies", "Banana Oat Cookies",
            cuisine: .american, method: .bake, minutes: 20, servings: 4,
            [(Pantry.banana, 240), (Pantry.rolledOats, 160), (Pantry.darkChocolate, 40),
             (Pantry.peanutButter, 32), (Pantry.cinnamon, 2)],
            steps: [
                "Heat the oven to 180 °C / 350 °F and line a baking sheet.",
                "Mash the bananas well, then stir in the peanut butter and cinnamon.",
                "Fold in the oats and chopped chocolate. The dough should hold together when pressed.",
                "Scoop 12 mounds and flatten them slightly, since they won't spread. Bake 12–15 minutes, until golden.",
                "Cool 5 minutes on the sheet. Three cookies are one serving.",
            ]
        ),
    ]

    /// Curated: the treats made to share across a table.
    static let dateNightIDs: Set<String> = [
        "treat.chocolate-strawberries",
        "treat.grilled-peaches",
        "treat.lava-cakes",
    ]

    static let byID: [String: HomeMeal] = Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })

    private static func treat(
        _ key: String,
        _ name: String,
        cuisine: MealCuisine,
        method: CookMethod,
        minutes: Int,
        servings: Int,
        _ ingredients: [(PantryItem, Double)],
        steps: [String]
    ) -> HomeMeal {
        let components = ingredients.map { MealComponent(item: $0.0, grams: $0.1) }
        let draft = HomeMeal(
            id: "treat.\(key)",
            name: name,
            cuisine: cuisine,
            course: .dessert,
            method: method,
            minutes: minutes,
            servings: servings,
            components: components,
            steps: steps,
            tags: []
        )
        return HomeMeal(
            id: draft.id,
            name: draft.name,
            cuisine: draft.cuisine,
            course: draft.course,
            method: draft.method,
            minutes: draft.minutes,
            servings: draft.servings,
            components: draft.components,
            steps: draft.steps,
            tags: HomeCookedMeals.derivedTags(for: draft, components: components, method: method, minutes: minutes)
        )
    }
}

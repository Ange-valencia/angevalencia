"""Sous-catégories du catalogue — source de vérité du menu latéral.

Associées aux catégories par leur nom. Chaque produit porte une
sous-catégorie (chaîne de caractères) qui sert à filtrer le menu,
ex. « Chaussures » sous « Mode ».
"""

SUBCATEGORIES: dict[str, list[str]] = {
    "Téléphones": [
        "Smartphones",
        "Accessoires téléphone",
        "Montres connectées",
    ],
    "Informatique": [
        "Ordinateurs portables",
        "Ordinateurs de bureau",
        "Tablettes",
        "Accessoires informatique",
        "Audio",
    ],
    "Mode": [
        "Mode Homme",
        "Mode Femme",
        "Mode Enfant & Bébé",
        "Chaussures",
        "Sacs & Maroquinerie",
        "Bijoux & Montres",
        "Accessoires",
    ],
    "Maison": [
        "Électroménager",
        "Ustensiles de cuisine",
        "Décoration",
        "Linge de maison",
        "Rangement & organisation",
    ],
    "Électronique": [
        "TV & Son",
        "Consoles & Gaming",
        "Photo & Vidéo",
        "Accessoires électroniques",
    ],
    "Autres": [
        "Beauté & Cosmétiques",
        "Puériculture & Jouets",
        "Sport & Loisirs",
        "Bricolage & Jardinage",
        "Divers",
    ],
}


def subcategories_of(category_name: str | None) -> list[str]:
    if not category_name:
        return []
    return SUBCATEGORIES.get(category_name, [])


# Mots-clés utilisés pour classer a posteriori les produits créés avant
# l'ajout des sous-catégories (reclassement best-effort au démarrage).
# Les termes génériques « homme »/« femme »/« enfant » ne figurent pas ici :
# ils apparaissent dans trop de noms et provoquent des faux positifs (ex.
# « Baskets nike Homme » associé à « Mode Homme » au lieu de « Chaussures »).
# L'admin tagge manuellement ces produits lors de la création/modification.
KEYWORDS: dict[str, list[str]] = {
    "Smartphones": [
        "smartphone", "iphone", "téléphone", "telephone", "galaxy",
        "redmi", "huawei", "poco", "infinix", "tecno", "xiaomi", "mate",
    ],
    "Accessoires téléphone": [
        "coque", "protège écran", "protège-écran", "chargeur", "câble",
        "cable", "powerbank", "power bank", "batterie externe", "écouteur",
        "écouteurs", "oreillette", "support téléphone", "tempered glass",
        "film hydrogel",
    ],
    "Montres connectées": [
        "montre connectée", "smartwatch", "apple watch", "pulseur",
        "bracelet connecté", "montre gps",
    ],
    "Ordinateurs portables": [
        "ordinateur portable", "laptop", "macbook", "thinkpad",
        "dell", "hp", "lenovo", "acer", "asus",
    ],
    "Ordinateurs de bureau": [
        "ordinateur de bureau", "desktop", "unité centrale", "imac",
        "pc gamer", "tour pc",
    ],
    "Tablettes": ["tablette", "ipad", "kindle", "surface"],
    "Accessoires informatique": [
        "clavier", "souris", "disque dur", "ssd", "clé usb", "usb",
        "mémoire ram", "mémoire", "webcam", "adaptateur", "hdmi",
        "housse laptop", "hub usb", "docking", "rack kvm",
    ],
    "Audio": [
        "enceinte", "enceintes", "baffle", "baffles", "haut-parleur",
        "haut parleur", "caisson", "casque audio", "écouteurs bluetooth",
    ],
    "Mode Homme": [
        "chemise", "pantalon", "jean", "jeans", "costume",
        "cravate", "polo", "boxer", "caleçon", "veste", "blazer",
        "t-shirt homme", "tee-shirt homme", "pantalon chino",
    ],
    "Mode Femme": [
        "robe de soirée", "robe", "jupe", "jupes", "blouse",
        "lingerie", "legging", "écharpe femme",
    ],
    "Mode Enfant & Bébé": [
        "bébé", "bebe", "kids", "garçon", "garcon", "fille",
        "barboteuse", "body bébé", "couche", "layette",
        "chauffe-biberon", "costume enfant", "robe enfant",
    ],
    "Chaussures": [
        "chaussure", "chaussures", "sneaker", "sneakers", "basket",
        "baskets", "sandale", "sandales", "botte", "bottes",
        "escarpin", "escarpins", "talon", "mocassin", "crocs",
        "paire de chaussures",
    ],
    "Sacs & Maroquinerie": [
        "sac à main", "sacoche", "sac", "sacs", "maroquinerie",
        "portefeuille", "portefeuilles", "cartable", "valise",
        "vanity", "sac fourre-tout",
    ],
    "Bijoux & Montres": [
        "bijou", "bijoux", "bague", "collier", "bracelet", "pendentif",
        "boucle d'oreille", "boucles d'oreilles", "chaîne", "parure",
        "montre", "montre classique", "montre analogique",
    ],
    "Accessoires": [
        "accessoire", "accessoires", "casquette", "bonnet", "écharpe",
        "foulard", "gants", "lunettes", "parapluie", "ceinture",
        "chapeau", "frenchy", "tour de cou",
    ],
    "Électroménager": [
        "électroménager", "frigo", "réfrigérateur", "congélateur",
        "micro-ondes", "four", "cuisinière", "machine à laver",
        "lave-linge", "ventilateur", "climatiseur", "fer à repasser",
        "aspirateur", "bouilloire", "mixeur", "robot",
    ],
    "Ustensiles de cuisine": [
        "casserole", "poêle", "poele", "marmite", "assiette",
        "couverts", "verres", "tasse", "planche", "couteau de cuisine",
        "presse-agrumes", "set de cuisine",
    ],
    "Décoration": [
        "décoration", "deco", "déco", "cadre", "luminaire", "lampe",
        "bougie", "vase", "tapis", "rideau", "plante artificielle",
        "mobilier",
    ],
    "Linge de maison": [
        "linge de maison", "drap", "draps", "couette", "oreiller",
        "serviette", "nappe", "voilage",
    ],
    "Rangement & organisation": [
        "rangement", "étagère", "étagères", "armoire", "placard",
        "boîte de rangement", "box de rangement", "panier", "crochet",
        "cintres",
    ],
    "TV & Son": [
        "télé", "tv", "television", "téléviseur", "enceinte", "enceintes",
        "barre de son", "sono", "home cinema", "home cinema", "écran",
        "projecteur", "vidéoprojecteur", "écouteurs",
    ],
    "Consoles & Gaming": [
        "console", "ps5", "ps4", "xbox", "switch", "playstation",
        "manette", "jeu vidéo", "jeux vidéo", "gaming", "casque gaming",
    ],
    "Photo & Vidéo": [
        "appareil photo", "camera", "caméra", "camescope", "drone",
        "gopro", "téléobjectif", "objectif", "trépied",
    ],
    "Accessoires électroniques": [
        "chargeur", "câble", "cable", "powerbank", "batterie externe",
        "housse", "adaptateur", "hub usb", "enceinte bluetooth",
        "support écran", "docking",
    ],
    "Beauté & Cosmétiques": [
        "beauté", "beaute", "cosmétique", "cosmetique", "maquillage",
        "crème", "creme", "sérum", "serum", "parfum", "shampooing",
        "lotion", "vernis", "gloss", "fond de teint", "rouge à lèvres",
    ],
    "Puériculture & Jouets": [
        "puériculture", "puericulture", "jouet", "jouets", "poussette",
        "chaise haute", "transat", "poupée", "poupee", "peluche",
        "jeu", "jeux", "bloc", "trotti",
    ],
    "Sport & Loisirs": [
        "sport", "loisirs", "musculation", "haltère", "haltere",
        "tapis de musculation", "ballon", "gants de boxe", "vélo",
        "bicyclette", "trottinette", "raquette", "maillot",
        "accessoire sport",
    ],
    "Bricolage & Jardinage": [
        "bricolage", "jardinage", "perceuse", "marteau", "tournevis",
        "pince", "outil", "outils", "râteau", "rateau", "scie",
        "tuyau d'arrosage",
    ],
    "Divers": ["divers", "lot", "cadeau", "gadget"],
}


def guess_subcategory(category_name: str | None, product_name: str) -> str | None:
    """Reclasse un produit dans une sous-catégorie de sa catégorie (best-effort)."""
    subs = subcategories_of(category_name)
    if not subs:
        return None
    text = (product_name or "").lower()
    if not text:
        return None
    for sub in subs:
        if any(keyword in text for keyword in KEYWORDS.get(sub, [])):
            return sub
    return None
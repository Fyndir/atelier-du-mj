# L'Atelier du MJ

Application web pour préparer du matériel de jeu de rôle imprimable :

- **Campagnes** : ensembles de donjons, créés à la main ou **depuis le PDF d'un livre**
  (donjons, plans, PNJ, monstres, objets et illustrations repérés automatiquement ;
  monstres manquants cherchés sur AideDD).
- **Donjons** : étages réunissant carte, jetons, PNJ / monstres et objets magiques,
  plus des **cartes point d'intérêt** numérotées ; imprimés d'un coup.
- **Cartes de donjon → tuiles** : importez une carte, l'application repère sa grille
  (ou vous laisse placer la case étalon), puis la découpe en tuiles au format papier
  de votre choix, avec **1 case = 1 pouce** par défaut.
- **Planches de jetons** : importez des images, réglez la taille de chaque jeton en
  pouces (1 × 1 po par défaut), composez une planche et imprimez-la.

Chaque utilisateur retrouve ses cartes, jetons et planches pour les réimprimer quand il veut.
L'application est entièrement privée : pas d'inscription publique, seuls les
administrateurs créent des comptes.

Écrite en **Elixir / Phoenix LiveView**, livrée en image **Docker**.

![Découpage d'une carte en tuiles](docs/screenshots/04-carte-decoupage.png)

---

## Sommaire

- [Fonctionnalités](#fonctionnalités)
- [Installation avec Docker](#installation-avec-docker)
- [Configuration](#configuration)
- [Développement local](#développement-local)
- [Tests](#tests)
- [Journaux applicatifs](#journaux-applicatifs)
- [Intégration continue et registre](#intégration-continue-et-registre)
- [Architecture](#architecture)
- [Contribuer](#contribuer)
- [Licence](#licence)

---

## Fonctionnalités

### Campagnes et import de livres PDF

Une **campagne** regroupe plusieurs donjons (et des fiches hors donjon : PNJ du
village, objets…). Elle se crée à la main ou **depuis le PDF numérique d'un livre** :

1. **Analyse** (tâche de fond, avec avancement) : texte et images du PDF sont
   extraits avec Poppler ; l'outil repère les **chapitres** (signets du PDF s'il en a,
   sinon taille des titres), les **donjons** (lieux numérotés « C1. Entrée », plans),
   leurs **niveaux** avec leur plan, les **blocs de statistiques** (PNJ si humanoïde,
   sinon monstre) et leur illustration, les **objets magiques** (ligne de type et de
   rareté) et les **créatures citées** avec leur nombre et leur lieu : « quatre
   squelettes (voir le Manuel des monstres) », « (cf. appendice) » ou, à la mode
   2014, « dix soldats (gardes LN) ».
   Un chapitre qui décrit plusieurs zones aux lettres différentes (E1… la cité,
   F1… la mine) donne **un donjon par zone**, avec les plans de cette zone
   (« Zone F » lu sur le plan) comme niveaux.
2. **Fenêtre de sélection** : la liste des donjons identifiés, avec pour chacun ses
   niveaux, plans, créatures (« bloc dans le livre » ou « recherche AideDD »), objets et
   illustrations. Cochez ceux à générer, nommez la campagne.
3. **Génération** : la campagne, ses donjons et niveaux, les plans (à calibrer), une
   fiche par créature, les jetons en quantité, les objets. Pour chaque créature,
   **la version 2024 est cherchée d'abord sur AideDD** (Manuel des monstres 2024),
   même si le livre la nomme à la mode 2014 : « capitaine bandit » → « Bandit,
   capitaine », « vétéran » → « Combattant, vétéran », « noble halfelin » → « Noble ».
   À défaut, la **fiche du livre** est utilisée (et listée dans les avertissements) ;
   **toute créature introuvable est signalée** pour que vous créiez sa fiche.

**Livres sans texte exploitable** : PDF numérisés, ou PDF dont chaque page est une
image unique avec une couche de texte OCR découpée en fragments (« l e s g ol e ms »).
L'outil le détecte et **relit chaque page par OCR** (Tesseract, français) : comptez
1 à 2 s par page et par cœur (≈ 10 min pour 470 pages sur 2 cœurs). Sur ces pages,
il **découpe les illustrations** (plus grande zone dessinée sans texte : dos des
cartes) et reconnaît **les plans pleine page** (presque sans texte, couverts de
dessin). Titres courants, numéros de page et **filigrane d'achat** (nom, n° de
commande) sont écartés. Les blocs de stats au **format 2014** (« Classe d'armure »,
« Points de vie », tableau FOR DEX…, « Dangerosité ») sont convertis.

Le repérage est heuristique : vérifiez et complétez ensuite donjons et fiches. Vos
PDF et les images extraites restent sur votre serveur (volume `app-data`).

![Sélection des donjons](docs/screenshots/20-import-selection.png)

### Commande d'une boîte imprimée (The Game Crafter)

Sur la page d'une **campagne** ou d'un **donjon**, le bouton **« Commander la boîte
imprimée »** prépare tout le matériel chez l'imprimeur à la demande
[The Game Crafter](https://www.thegamecrafter.com) (TGC), dans une **boîte de jeu**
dont le dessus est, pour un donjon, l'**image choisie pour lui** (bloc « Image du
donjon » de sa page), sinon la **couverture du livre** importé (sans la bande du
filigrane d'achat) ou, à défaut, un dessus générique au nom de la campagne :

- **plans à l'échelle (1 case = 1 po), chacun sur une seule pièce** : l'application
  choisit, dans le catalogue de TGC, le plus petit plateau ou tapis rectangulaire où
  le plan tient entier (tourné si besoin). Un plan trop grand pour toute pièce est
  découpé en plateaux de 10 × 10 po (avertissement) ;
- **cartes** (PNJ, monstres, objets, points d'intérêt) dans un deck poker, tarot ou mini,
  la **carte d'aide du MJ** dans un deck mini, avec leurs dos et fond perdu ;
- **jetons de 1 po** prédécoupés, en quantité (cumulée sur les étages) ;
- **feutres effaçables** (pièces du catalogue TGC), en option.

Chaque pièce est rendue à 300 ppp, au pixel près (page d'export imprimée en PDF par
Chromium sans interface, puis `pdftoppm`). Le jeu est créé dans **votre compte TGC** ;
l'application donne le lien de son **éditeur**, où vous vérifiez les épreuves,
le mettez au panier (« Buy », au prix coûtant) et **payez sur leur site**.
L'identifiant et le mot de passe TGC sont demandés à chaque commande et **jamais
enregistrés**.

**Régénérer la commande** (après avoir calibré un plan, ajouté une carte…) : le bouton
sous la dernière commande en relance une avec les mêmes options et, case cochée,
supprime l'ancien jeu chez TGC une fois le nouveau prêt. Les tableaux de référence
rattachés à une carte (domaines d'un dieu…) partent avec elle.

**Écrire au feutre effaçable** sur les plans et les cartes : cochez « Surfacing ›
UV coating » sur la page du jeu chez TGC avant de payer (≈ 0,25 $ par planche) ;
leur API ne permet pas de l'activer à distance, l'application vous le rappelle.

Configuration : l'administrateur crée une clé d'API sur un compte TGC
« développeur » et la renseigne dans `TGC_API_KEY_ID`. Les conditions de TGC
demandent de détenir les droits sur les images envoyées : à vous de juger pour un
exemplaire à usage personnel.

![Commande de la boîte](docs/screenshots/22-commande-boite.png)

### Points d'intérêt

Dans chaque donjon, des **points d'intérêt numérotés** (titre, déclencheur pour le MJ,
étage, texte de la carte). À l'impression du donjon : une **petite carte MJ**
(44 × 63 mm) qui récapitule numéros, titres et déclencheurs, puis une **carte
point d'intérêt** par numéro (format choisi), avec son numéro au dos.

### Donjons

Un donjon, enregistré dans votre profil, réunit **étage par étage** :

- **la carte** de l'étage (choisie dans vos cartes ou importée sur place) ;
- **sa planche de jetons** : jetons de la bibliothèque, images importées, ou **jeton
  généré depuis une fiche** de PNJ / monstre (son illustration, sinon un jeton
  générique à ses initiales, à la taille de la créature : G = 2 po, TG = 3 po…) ;
- **ses PNJ et monstres** et **ses objets magiques** : une carte par fiche, depuis
  vos cartes D&D, un lien AideDD ou une carte vierge.

Choisissez le nombre d'étages à la création ; ajoutez, renommez, réordonnez ou
supprimez-les ensuite.

**Impression du donjon** : un seul document avec, pour chaque étage, une page de
garde (contenu de l'étage), les tuiles de la carte, la planche de jetons et les
cartes de PNJ / objets avec leurs dos. Étages, contenu, format des cartes et dos
sont au choix ; chaque partie garde son format de papier. Avec les dos, des versos
blancs sont insérés pour que tout le document s'imprime en recto verso.

![Donjon](docs/screenshots/18-donjon.png)

### Cartes de donjon → tuiles imprimables

1. **Import** d'une ou plusieurs images (PNG, JPEG, WebP, GIF). Le type réel du fichier
   est vérifié côté serveur : un fichier qui n'est pas une image est refusé.
2. **Détection de la case étalon.** À l'ouverture d'une carte non calibrée, le
   navigateur analyse l'image et cherche une grille régulière (lignes répétées à
   intervalle constant). S'il en trouve une, il propose la taille d'une case en
   pixels et la position de la grille, affichées en surimpression pour vérification.
3. **Placement manuel.** Si aucune grille n'est détectée (ou si la proposition ne
   convient pas), l'utilisateur trace un rectangle sur une case de la carte. Pour
   plus de précision, il peut couvrir un bloc de N × N cases et indiquer N. Les
   valeurs restent ajustables au pixel près.
4. **Réglages d'impression** : papier (A5, A4, A3, A2, US Letter, Legal, Tabloid),
   orientation, marges et taille d'une case imprimée (en pouces, 1 par défaut).
   L'aperçu montre le découpage, le nombre de pages, suggère l'orientation la
   plus économe et signale une **résolution d'impression trop faible** (pixels par
   pouce imprimé) quand l'image source est trop petite pour un rendu net.
5. **Impression** : une page par tuile, dimensionnée en pouces réels. Les tuiles
   sont coupées **le long des lignes de la grille** (nombre entier de cases), avec
   un repère (A1, A2, B1…) pour l'assemblage. Option d'affichage de la grille.

6. **Effacement des textes et numéros** (option à cocher à l'import, ou bouton sur la
   carte) :
   - détection automatique des **pastilles numérotées** (disque clair cerclé de
     sombre, typique des cartes du commerce) et des **textes** (titre, légendes) par
     reconnaissance de caractères (OCR Tesseract.js, exécuté dans le navigateur) ;
   - les zones trouvées s'affichent en rose : un clic sur une zone la conserve, un
     rectangle tracé à la main en ajoute une ;
   - le remplissage reprend les pixels situés à une ou deux cases de distance, ce
     qui prolonge la grille et la texture du sol ; le reste est complété depuis les
     bords ;
   - l'image d'origine est conservée : **Revenir à l'original** à tout moment.

   Limites : un grand texte posé sur une illustration (titre sur une cascade…) laisse
   une zone floue ; les petits textes à empattements peuvent échapper à l'OCR et sont
   à tracer à la main.

![Calibrage manuel](docs/screenshots/06-calibrage-manuel.png)

| Textes détectés | Après effacement |
| --- | --- |
| ![Textes détectés](docs/screenshots/11-textes-detectes.png) | ![Textes effacés](docs/screenshots/12-textes-effaces.png) |

### Jetons et planches

- Import de plusieurs images à la fois, avec taille et forme (carré / rond) par défaut.
- Taille de chaque jeton **en pouces** (de 0,25 à 10 po), saisie libre ou boutons
  rapides ½, 1, 2, 3, 4 po (tailles de créatures usuelles). Équivalent en cm affiché.
- Image de **verso** facultative par jeton (sinon le verso reprend le recto).
- Planches : pour chaque jeton, **nombre d'exemplaires** et case **recto verso** ;
  papier, orientation, marges et espacement ; aperçu des pages en direct (rectos et
  versos) ; les plus grands jetons sont placés en premier.
- Deux modes pour les jetons recto verso :
  - **par l'imprimante** : chaque feuille est suivie de sa page verso, où les jetons
    sont placés en miroir (imprimer en recto verso, retournement sur le bord long en
    portrait, sur le bord court en paysage) ;
  - **à plier** : recto et verso (retourné) empilés avec une ligne de pliure.

| Jetons | Planche |
| --- | --- |
| ![Jetons](docs/screenshots/07-jetons.png) | ![Planche](docs/screenshots/08-planche.png) |

### Cartes D&D 2024 (monstres, PNJ, sorts, objets magiques)

- **Import depuis AideDD** : collez l'adresse d'une fiche (monstre, sort ou objet) ;
  le serveur lit cette seule page, à votre demande, et remplit la carte. L'adresse
  d'origine est conservée sur la carte. Rien n'est aspiré ni mis en cache.
- **Import depuis une photo** : photo ou capture d'un bloc de statistiques en
  français, lue par OCR dans le navigateur (Tesseract.js, langue française), puis
  découpée en champs : CA, initiative, PV, vitesse, caractéristiques (valeur,
  modificateur, sauvegarde), compétences, sens, langues, FP, Traits / Actions /
  Actions bonus / Réactions / Actions légendaires ; pour un sort : temps
  d'incantation, portée, composantes, durée, niveaux supérieurs.
- **Édition** de tous les champs avec **aperçu en direct** au format choisi ;
  carte vierge, duplication.
- **Impression** au format **poker 63 × 88 mm**, **tarot 70 × 120 mm** ou
  **A6 105 × 148 mm**, sur le papier de votre choix : la police est réduite pour
  que tout tienne, puis le texte est réparti sur plusieurs cartes numérotées
  (1/2, 2/2) si besoin ; cartes jointives avec traits de coupe.

- **Dos de carte** : l'illustration de la carte (image envoyée, cadrage « remplir »
  ou « image entière »), sinon un dos générique qui indique le type : Monstre, PNJ,
  Sort, Objet magique. À l'impression, chaque page de rectos est suivie de la page
  des dos, colonnes inversées pour tomber pile en recto verso (retournement sur le
  bord long) ; option « sans les dos ».

- **Illustrations libres** : depuis l'éditeur, recherche d'images sous licence libre
  (Creative Commons, domaine public : Wikimedia Commons, Flickr…) via
  [Openverse](https://openverse.org). L'image choisie est téléchargée sur votre
  serveur ; son auteur et sa licence sont indiqués en petit au dos de la carte.
  Vous pouvez aussi envoyer votre propre image.

![Dos génériques](docs/screenshots/17-dos-generiques.png)

Le contenu des fiches reste la propriété de ses ayants droit (Wizards of the Coast,
traductions AideDD) : ces cartes sont destinées à votre usage personnel à la table.

### Comptes et sécurité

- Toute l'application est derrière une connexion (e-mail + mot de passe, haché en PBKDF2).
- **Aucune page d'inscription** : les comptes sont créés dans *Utilisateurs*, réservé
  aux administrateurs (création, droits admin, réinitialisation de mot de passe,
  suppression). Le dernier administrateur ne peut pas être supprimé.
- Le premier administrateur est créé au démarrage à partir de `ADMIN_EMAIL` /
  `ADMIN_PASSWORD` s'il n'en existe aucun.
- Chaque utilisateur peut changer son mot de passe (*Mon compte*) ; cela ferme ses
  autres sessions.
- Les images ne sont servies qu'à leur propriétaire.

### Bien imprimer

Les pages d'impression sont dimensionnées en pouces réels. Dans la boîte d'impression
du navigateur, choisissez **échelle 100 %** (« Taille réelle ») et **marges : aucune**,
avec le même papier que celui choisi dans l'application. Mesurez une case après la
première impression : elle doit faire exactement 1 pouce (2,54 cm).

---

## Installation avec Docker

Prérequis : Docker et Docker Compose.

```bash
git clone <url-du-dépôt> atelier_mj
cd atelier_mj
cp .env.example .env
# Éditez .env : mots de passe, SECRET_KEY_BASE (openssl rand -base64 48), administrateur
docker compose up -d --build
```

Docker Desktop (ou le démon Docker) doit être démarré. Dans `.env`, évitez le
caractère `$` dans les valeurs (docker compose le lit comme une variable et
tronque la valeur sans erreur) ou mettez la valeur entre apostrophes.
`SECRET_KEY_BASE` doit faire au moins 64 caractères : `openssl rand -base64 48`
en donne une valide.

L'application est disponible sur <http://localhost:4000>. Connectez-vous avec
`ADMIN_EMAIL` / `ADMIN_PASSWORD`, puis créez les comptes des joueurs dans
**Utilisateurs**.

Au démarrage, le conteneur applique les migrations de base de données puis crée
l'administrateur initial si nécessaire. Les images et les journaux sont dans le
volume `app-data` (`/app/data`), la base dans `db-data`.

### Utiliser l'image publiée

La CI publie l'image sur le registre GitHub (GHCR). Pour l'utiliser au lieu de la
construire, renseignez dans `.env` :

```bash
ATELIER_MJ_IMAGE=ghcr.io/<propriétaire>/atelier_mj:latest
```

puis `docker compose pull && docker compose up -d`.

### Derrière un reverse proxy (HTTPS)

Renseignez `PHX_HOST` (votre domaine), `PHX_URL_SCHEME=https` et `PHX_URL_PORT=443`
pour que les connexions LiveView (WebSocket) soient acceptées.

---

## Configuration

| Variable | Obligatoire | Défaut | Rôle |
| --- | --- | --- | --- |
| `DATABASE_URL` | oui (prod) | — | `ecto://user:pass@hôte/base` (fourni par compose) |
| `SECRET_KEY_BASE` | oui (prod) | — | Signature des sessions, 64 caractères min. |
| `PHX_HOST` | non | `localhost` | Nom d'hôte public |
| `PHX_URL_SCHEME` / `PHX_URL_PORT` | non | `https` / `443` | URL publique (compose : `http` / `4000`) |
| `PORT` | non | `4000` | Port d'écoute HTTP |
| `PHX_IPV6` | non | `false` | Écouter aussi en IPv6 |
| `ADMIN_EMAIL` / `ADMIN_PASSWORD` | au 1er démarrage | — | Administrateur initial (mot de passe ≥ 10 caractères) |
| `UPLOAD_DIR` | non | `/app/data/uploads` | Stockage des images |
| `MAX_UPLOAD_MB` | non | `40` | Taille maximale d'une image |
| `MAX_PDF_MB` | non | `500` | Taille maximale d'un PDF de campagne |
| `LOG_FILE` | non | `/app/data/logs/atelier_mj.log` | Journal fichier (rotation) |
| `LOG_LEVEL` | non | `info` | `debug`, `info`, `warning`, `error` |
| `POOL_SIZE` | non | `10` | Connexions à la base |
| `TGC_API_KEY_ID` | non | — | Clé d'API The Game Crafter : active la commande de boîtes imprimées |
| `CHROMIUM_PATH` | non | `chromium` du système | Navigateur sans interface qui rend les pièces commandées |

---

## Développement local

Prérequis : Elixir ≥ 1.15 (OTP ≥ 25), PostgreSQL, Node.js, Poppler (`poppler-utils`,
pour l'import de PDF), et pour les livres numérisés Tesseract (`tesseract-ocr`,
`tesseract-ocr-fra`) et MuPDF (`mupdf-tools`, signets du PDF). Pas de bundler JavaScript :
les clients Phoenix et LiveView sont servis depuis les dépendances.

Node.js (≥ 20) est nécessaire une fois, pour récupérer l'OCR Tesseract.js servi par
l'application (`mix assets.setup`, inclus dans `mix setup`).

```bash
# PostgreSQL local (identifiants postgres/postgres par défaut, voir config/dev.exs)
docker run -d --name tf-pg -p 5432:5432 -e POSTGRES_PASSWORD=postgres postgres:16-alpine

mix setup          # dépendances, base, administrateur de dev
mix phx.server     # http://localhost:4000
```

En développement, l'administrateur créé par `mix setup` est `admin@example.com` /
`change-me-please` (modifiable via `ADMIN_EMAIL` / `ADMIN_PASSWORD`).

Après le premier `mix deps.get`, **versionnez `mix.lock`** pour figer les versions.

---

## Tests

### Tests unitaires et d'intégration (ExUnit)

```bash
mix test
```

Ils couvrent le découpage en tuiles, la mise en page des planches, la lecture des
formats d'image, les comptes, l'authentification (pas d'inscription, accès admin,
isolation des données entre utilisateurs) et les écrans LiveView.

### Tests de bout en bout (Playwright)

Ils pilotent un vrai navigateur contre une instance démarrée, y compris la détection
de grille et les dimensions physiques des pages imprimées.

```bash
docker compose up -d --build        # avec ADMIN_EMAIL / ADMIN_PASSWORD définis
cd e2e
npm ci
npx playwright install chromium
E2E_ADMIN_EMAIL=... E2E_ADMIN_PASSWORD=... npx playwright test
```

Variables : `E2E_BASE_URL` (défaut `http://localhost:4000`), `E2E_ADMIN_EMAIL`,
`E2E_ADMIN_PASSWORD`, `E2E_CHROME_CHANNEL=chrome` pour utiliser un Chrome installé.
Les captures d'écran sont écrites dans `e2e/screenshots/`.

Les images de test sont générées par `elixir e2e/fixtures/generate.exs`, et le PDF
de campagne **fictive** (`test/fixtures/campagne-test.pdf`) par
`node e2e/fixtures/make-campaign-pdf.js`.

---

## Journaux applicatifs

- **Console** (`docker compose logs -f app`) : horodatage, niveau, métadonnées.
- **Fichier** `/app/data/logs/atelier_mj.log` (volume `app-data`), rotation à 10 Mo,
  5 archives compressées. Activable en développement avec `LOG_FILE=...`.

Chaque requête porte son `request_id` et l'utilisateur connecté (`user_id`). Les
événements métier ont un champ `event` facile à filtrer :

| Événement | Quand |
| --- | --- |
| `app_started` | démarrage |
| `login_success`, `login_failure`, `logout` | connexions (échecs avec IP) |
| `user_created`, `user_deleted`, `password_changed`, `password_reset`, `forbidden`, `admin_missing` | comptes et accès |
| `map_uploaded`, `grid_detected`, `grid_not_found`, `map_calibrated`, `map_printed`, `map_deleted` | cartes |
| `text_detected`, `text_detection_failed`, `map_cleaned`, `map_restored` | effacement des textes |
| `dungeon_created`, `dungeon_printed`, `token_from_card` | donjons |
| `pdf_import_created`, `pdf_import_analyzed`, `pdf_import_failed`, `pdf_import_ocr`, `campaign_generated`, `campaign_generation_failed` | import de livres |
| `print_order_started`, `print_order_ready`, `print_order_failed`, `print_order_part_failed` | commandes de boîtes (jamais d'identifiants) |
| `card_imported`, `card_import_failed`, `card_created`, `card_image_set`, `image_search_failed`, `cards_printed` | cartes D&D |
| `token_uploaded`, `token_back_set`, `token_deleted`, `sheet_created`, `sheet_printed` | jetons et planches |

```bash
docker compose exec app grep "event=login_failure" /app/data/logs/atelier_mj.log
```

Une sonde `GET /health` renvoie l'état de l'application et de la base (utilisée par
le `HEALTHCHECK` Docker).

---

## Intégration continue et registre

Workflow `.github/workflows/ci.yml` :

1. **test** — `mix format --check-formatted`, compilation sans warning (test et prod), `mix test`.
2. **e2e** — construction de l'image Docker, démarrage avec PostgreSQL via compose,
   tests Playwright. Captures, rapport et journaux publiés en artefacts.
3. **publish** — uniquement sur `main` et les tags `v*`, **et seulement si les e2e
   passent** : l'image est poussée sur `ghcr.io/<propriétaire>/<dépôt>`
   (tags `latest`, branche, `sha-…`, version sémantique).

Aucun secret supplémentaire n'est nécessaire : la publication utilise `GITHUB_TOKEN`.

---

## Architecture

```
lib/
  atelier_mj/
    accounts.ex            comptes, administrateur initial
    maps.ex                cartes (import, calibrage, plan de découpe)
    tokens.ex              jetons et planches
    dungeons.ex            donjons, étages, points d'intérêt (références vers cartes, planches, fiches)
    campaigns.ex           campagnes ; import PDF (campaigns/pdf_extractor.ex : Poppler,
                           campaigns/analyzer.ex : repérage des donjons et fiches)
    cards.ex               cartes D&D ; cards/parser.ex (bloc de stats → champs),
                           cards/aidedd.ex (import d'une fiche AideDD),
                           cards/image_search.ex (illustrations libres, Openverse)
    http.ex                requêtes sortantes (TLS vérifié, adresses publiques seulement)
    printing/paper.ex      formats de papier (pouces)
    printing/tiler.ex      découpage d'une carte en tuiles alignées sur la grille
    printing/sheet_layout.ex  placement des jetons sur les pages
    image_info.ex          type et dimensions des images (PNG/JPEG/GIF/WebP)
    storage.ex             fichiers sur disque, par utilisateur
    log_setup.ex           journal fichier avec rotation
    release.ex             migrations + admin initial (Docker)
  atelier_mj_web/
    user_auth.ex           sessions, accès authentifié / admin
    live/                  écrans LiveView (cartes, jetons, planches, admin)
    controllers/           connexion, fichiers, pages d'impression
priv/static/js/app.js      LiveView, détection de grille, tracé manuel, OCR et effacement
assets/                    récupération de Tesseract.js (npm) vers priv/static/tesseract
e2e/                       tests Playwright
```

Le découpage et la mise en page sont des fonctions pures, testées unitairement. La
détection de grille tourne dans le navigateur (canvas) :

1. repérage des pixels appartenant à une **ligne fine** (plus sombres ou plus clairs
   que leurs voisins), comptés par colonne et par ligne ; une grille pâle, même
   limitée aux sols d'une carte illustrée, produit des pics réguliers ;
2. autocorrélation des profils, puis recherche de la taille de case qui aligne le
   mieux un « peigne » de multiples sur les deux axes, en écartant les multiples de
   la vraie case ;
3. recherche de phase pour positionner la grille.

---

## Contribuer

- Une branche par fonctionnalité, PR vers `main`.
- La PR suit le modèle `.github/pull_request_template.md` : fonctionnalités, **captures
  d'écran** (artefact `e2e-screenshots` de la CI) et **cas à tester** pour le relecteur.
- Toute fonctionnalité vient avec ses tests e2e ; rien n'est publié tant qu'ils ne passent pas.
- Ne versionnez aucune donnée personnelle ni secret (`.env` est ignoré).

## Licence

Composants tiers servis par l'application : [Tesseract.js](https://github.com/naptha/tesseract.js)
et tesseract.js-core (Apache-2.0), données de langue `@tesseract.js-data/eng` et `fra` (MIT).

[GNU Affero General Public License v3.0 ou ultérieure](LICENSE) (AGPL-3.0-or-later).
Toute version modifiée mise à disposition, y compris via un réseau, doit publier
son code source sous la même licence.

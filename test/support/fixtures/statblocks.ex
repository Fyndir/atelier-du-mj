defmodule AtelierMj.Fixtures.StatBlocks do
  @moduledoc """
  Blocs de statistiques inventés pour les tests (contenu original, au format
  des fiches D&D 2024 en français).
  """

  # Texte tel qu'il sort d'une fiche HTML : tableau de caractéristiques aplati.
  def monster_text do
    """
    Rôdeur des tourbières
    Monstruosité de taille M, Neutre mauvais
    CA 14
    Initiative +3 (13)
    Pv 45 (7d8 + 14)
    Vitesse 9 m, nage 6 m
    MOD
    JdS
    FOR
    16
    +3
    +3
    DEX
    16
    +3
    +5
    CON
    14
    +2
    +2
    INT
    7
    −2
    −2
    SAG
    12
    +1
    +1
    CHA
    6
    −2
    −2
    Compétences Discrétion +5, Perception +3
    Résistances poison
    Sens vision dans le noir 18 m ; Perception passive 13
    Langues comprend le commun mais ne parle pas
    FP 3 (PX 700 ; BM +2)
    Traits
    Amphibie. Le rôdeur peut respirer à l'air libre et sous l'eau.
    Camouflage des marais. Le rôdeur a l'avantage aux jets de Dextérité (Discrétion)
    effectués pour se cacher dans un marécage.
    Actions
    Attaques multiples. Le rôdeur effectue deux attaques de Griffes.
    Griffes. Jet d'attaque au corps à corps : +5, allonge 1,50 m. Touché : 7 (1d8 + 3) dégâts tranchants.
    Réactions
    Plongeon. Lorsqu'une créature le rate, le rôdeur se déplace de 3 m sans provoquer d'attaque d'opportunité.
    Bestiaire maison (test)
    """
  end

  # Texte comme le donne un OCR : libellés et valeurs sur une ligne, signes « - ».
  def monster_ocr_text do
    """
    Golem de lanternes
    Créature artificielle de taille G, Sans alignement
    CA 17 Initiative -1 (9)
    PV 93 (11d10 + 33)
    Vitesse 6 m
    FOR 20 +5 +5 DEX 8 -1 -1 CON 17 +3 +3
    INT 3 -4 -4 SAG 10 +0 +0 CHA 1 -5 -5
    Immunités feu, poison ; Charmé, Empoisonné
    Sens vision dans le noir 36 m ; Perception passive 10
    Langues —
    FP 6 (PX 2 300 ; BM +3)
    Actions
    Coup de poing. Jet d'attaque au corps à corps : +8, allonge 1,50 m.
    Touché : 16 (2d10 + 5) dégâts contondants.
    """
  end

  def spell_text do
    """
    Pluie d'étincelles
    Niveau 2 - Évocation (Ensorceleur, Magicien)
    Temps d'incantation : action
    Portée : 18 mètres
    Composantes : V, S, M (une pincée de limaille de fer)
    Durée : instantanée
    Des étincelles tombent dans un cube de 3 mètres d'arête centré sur un point
    à portée. Chaque créature dans la zone effectue un jet de sauvegarde de
    Dextérité. Échec : 3d6 dégâts de feu. Réussite : moitié moins de dégâts.
    Emplacement de sort de niveau supérieur. Les dégâts augmentent de 1d6 par niveau d'emplacement au-delà du 2.
    """
  end

  def item_text do
    """
    Boussole du voyageur égaré
    Objet merveilleux, peu commun (nécessite un lien)
    Tant que vous tenez cette boussole, vous savez toujours où se trouve le nord.
    Une fois par jour, vous pouvez lui demander la direction du dernier lieu
    où vous avez dormi.
    """
  end

  @doc "Page HTML imitant une fiche AideDD (structure générique)."
  def monster_html do
    """
    <!DOCTYPE html><html><head><title>Rôdeur des tourbières</title>
    <script>var x = 1;</script></head>
    <body>
      <nav><a href="/">Accueil</a> <a href="/monstres">Monstres</a></nav>
      <div class="content"><div class="bloc">
        <h1>Rôdeur des tourbières</h1>
        <div class="type">Monstruosité de taille M, Neutre mauvais</div>
        <div class="red">
          <strong>CA</strong> 14 <strong>Initiative</strong> +3 (13)<br>
          <strong>Pv</strong> 45 (7d8 + 14)<br>
          <strong>Vitesse</strong> 9 m, nage 6 m
          <table class="carac">
            <tr><th></th><th></th><th>MOD</th><th>JdS</th></tr>
            <tr><th>FOR</th><td>16</td><td>+3</td><td>+3</td></tr>
            <tr><th>DEX</th><td>16</td><td>+3</td><td>+5</td></tr>
            <tr><th>CON</th><td>14</td><td>+2</td><td>+2</td></tr>
            <tr><th>INT</th><td>7</td><td>−2</td><td>−2</td></tr>
            <tr><th>SAG</th><td>12</td><td>+1</td><td>+1</td></tr>
            <tr><th>CHA</th><td>6</td><td>−2</td><td>−2</td></tr>
          </table>
          <strong>Compétences</strong> Discrétion +5, Perception +3<br>
          <strong>Sens</strong> vision dans le noir 18 m ; Perception passive 13<br>
          <strong>Langues</strong> comprend le commun mais ne parle pas<br>
          <strong>FP</strong> 3 (PX 700 ; BM +2)
        </div>
        <div class="rub">Actions</div>
        <p><strong><em>Griffes</em></strong>. <em>Jet d'attaque au corps à corps</em> : +5, allonge 1,50 m. <em>Touché</em> : 7 (1d8 + 3) dégâts tranchants.</p>
        <div class="source">Bestiaire maison (test)</div>
      </div></div>
      <footer>© AideDD</footer>
    </body></html>
    """
  end
end

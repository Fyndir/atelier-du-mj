defmodule AtelierMj.FakeAideDD do
  @moduledoc "Remplace l'accès réseau à AideDD dans les tests (fiches inventées)."
  alias AtelierMj.Fixtures.StatBlocks

  @generic %{
    "squelette" => {"Squelette", "Mort-vivant de taille M, Loyal mauvais", "13", "13 (2d8 + 4)"},
    "nuee-de-rats" => {"Nuée de rats", "Bête de taille M, Sans alignement", "10", "14 (4d8 − 4)"},
    "ogre" => {"Ogre", "Géant de taille G, Chaotique mauvais", "11", "68 (8d10 + 24)"},
    "bandit-capitaine" =>
      {"Bandit, capitaine", "Humanoïde de taille M, Neutre", "15", "52 (8d8 + 16)"},
    "combattant-veteran" =>
      {"Combattant, vétéran", "Humanoïde de taille M, Neutre", "17", "65 (10d8 + 20)"},
    "noble" => {"Noble", "Humanoïde de taille M, Neutre", "15", "9 (2d8)"}
  }

  # Index des monstres 2024 (liens comme sur le site).
  def fetch("https://www.aidedd.org/monster/fr/") do
    links =
      [
        {"Rôdeur des tourbières", "rodeur-des-tourbieres"}
        | Enum.map(@generic, fn {slug, {name, _, _, _}} -> {name, slug} end)
      ]
      |> Enum.map_join("\n", fn {name, slug} ->
        ~s(<a href="https://www.aidedd.org/monster/fr/#{slug}">#{name}</a>)
      end)

    {:ok, "<html><body><a href=\"/\">Accueil</a>#{links}</body></html>"}
  end

  def fetch("https://www.aidedd.org/monster/fr/rodeur-des-tourbieres"),
    do: {:ok, StatBlocks.monster_html()}

  def fetch("https://www.aidedd.org/monster/fr/vide"),
    do: {:ok, "<html><body><p>Rien</p></body></html>"}

  # Page de vérification anti-robot servie à la place d'une fiche.
  def fetch("https://www.aidedd.org/monster/fr/verification"),
    do:
      {:ok,
       "<html><head><title>Please wait while your request is being verified...</title></head>" <>
         "<body><h1>Please wait while your request is being verified...</h1></body></html>"}

  def fetch("https://www.aidedd.org/monster/fr/" <> slug) do
    case @generic[slug] do
      {name, meta, ac, hp} -> {:ok, page(name, meta, ac, hp)}
      nil -> {:error, :not_found}
    end
  end

  # Index des monstres 2014 (liens relatifs comme sur le site).
  def fetch("https://www.aidedd.org/monster-dnd5/fr/") do
    links =
      [
        {"Troglodyte", "troglodyte"},
        {"Méphite vaporeux", "mephite-vaporeux"},
        {"Guerrier tribal", "guerrier-tribal"},
        {"Roi/reine lézard", "roi-reine-lezard"}
      ]
      |> Enum.map_join("\n", fn {name, slug} ->
        ~s(<a href='../dnd/monstres.php?vf=#{slug}' target='_blank'>#{name}</a>)
      end)

    {:ok, "<html><body><a href=\"/\">Accueil</a>#{links}</body></html>"}
  end

  def fetch("https://www.aidedd.org/dnd/monstres.php?vf=troglodyte"),
    do:
      {:ok,
       "<html><body><h1>Troglodyte</h1><img src='https://www.aidedd.org/dnd/images/troglodyte.jpg' loading='lazy'></body></html>"}

  def fetch("https://www.aidedd.org/dnd/monstres.php?vf=guerrier-tribal"),
    do:
      {:ok,
       page(
         "Guerrier tribal",
         "Humanoïde (toute race) de taille M, tout alignement",
         "12",
         "11 (2d8 + 2)"
       )}

  def fetch(_url), do: {:error, :not_found}

  defp page(name, meta, ac, hp) do
    """
    <html><body><nav>Menu</nav>
    <h1>#{name}</h1><div>#{meta}</div>
    <div><strong>CA</strong> #{ac} <strong>Initiative</strong> +1 (11)<br><strong>Pv</strong> #{hp}<br><strong>Vitesse</strong> 9 m</div>
    <div>FOR 10 +0 +0 DEX 12 +1 +1 CON 10 +0 +0 INT 6 −2 −2 SAG 8 −1 −1 CHA 5 −3 −3</div>
    <div>FP 1 (PX 200 ; BM +2)</div>
    <div class="rub">Actions</div>
    <p>Coup. Jet d'attaque au corps à corps : +3, allonge 1,50 m. Touché : 4 (1d6 + 1) dégâts contondants.</p>
    <div>Fiche de test</div>
    <div>Source : fiche simulée</div>
    </body></html>
    """
  end
end

defmodule AtelierMj.FakeImageSearch do
  @moduledoc "Remplace l'API Openverse dans les tests."

  def get_json("https://api.openverse.org/v1/images/?" <> query) do
    if query =~ "introuvable" do
      {:ok, Jason.encode!(%{"result_count" => 0, "results" => []})}
    else
      {:ok,
       Jason.encode!(%{
         "result_count" => 2,
         "results" => [
           %{
             "id" => "aaa-111",
             "title" => "Wyvern sketch",
             "url" => "https://upload.example.org/wyvern.png",
             "thumbnail" => "https://api.openverse.org/v1/images/aaa-111/thumb/",
             "creator" => "Ada",
             "license" => "by",
             "license_version" => "4.0",
             "license_url" => "https://creativecommons.org/licenses/by/4.0/",
             "foreign_landing_url" => "https://commons.example.org/File:Wyvern.png",
             "source" => "wikimedia",
             "width" => 800,
             "height" => 1000
           },
           %{
             "id" => "bbb-222",
             "title" => "Old dragon engraving",
             "url" => "https://upload.example.org/dragon.png",
             "thumbnail" => "https://api.openverse.org/v1/images/bbb-222/thumb/",
             "creator" => "Anonyme",
             "license" => "pdm",
             "license_version" => "1.0",
             "foreign_landing_url" => "https://commons.example.org/File:Dragon.png",
             "source" => "wikimedia"
           }
         ]
       })}
    end
  end

  def get_image("https://upload.example.org/wyvern.png"),
    do: {:ok, AtelierMj.TestPNG.solid(40, 50, 120)}

  def get_image(_), do: {:error, :not_found}
end

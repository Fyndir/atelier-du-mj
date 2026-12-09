defmodule AtelierMj.Fixtures do
  @moduledoc "Données de test."

  alias AtelierMj.{Accounts, Maps, Tokens, TestPNG}

  def unique_email, do: "user#{System.unique_integer([:positive])}@example.com"
  def valid_password, do: "mot-de-passe-solide"

  def user_fixture(attrs \\ %{}) do
    {:ok, user} =
      attrs
      |> Enum.into(%{email: unique_email(), password: valid_password()})
      |> Accounts.create_user()

    user
  end

  def tmp_png(bin) do
    path = Path.join(System.tmp_dir!(), "tf-#{System.unique_integer([:positive])}.png")
    TestPNG.write!(path, bin)
  end

  def map_fixture(user, opts \\ []) do
    png =
      TestPNG.grid(
        Keyword.get(opts, :width, 400),
        Keyword.get(opts, :height, 300),
        Keyword.get(opts, :cell, 50)
      )

    {:ok, map} = Maps.create_map_from_upload(user, tmp_png(png), "donjon.png")

    if Keyword.get(opts, :calibrated, false) do
      cell = Keyword.get(opts, :cell, 50) * 1.0

      {:ok, map} =
        Maps.calibrate(map, %{
          cell_w_px: cell,
          cell_h_px: cell,
          offset_x: 0.0,
          offset_y: 0.0,
          calibration_source: "manual"
        })

      map
    else
      map
    end
  end

  def token_fixture(user, attrs \\ %{}) do
    {:ok, token} =
      Tokens.create_token_from_upload(user, tmp_png(TestPNG.solid(64, 64)), "gobelin.png", attrs)

    token
  end
end

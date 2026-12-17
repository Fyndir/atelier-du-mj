defmodule AtelierMjWeb.Router do
  use AtelierMjWeb, :router

  import AtelierMjWeb.UserAuth

  pipeline :browser do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :fetch_live_flash
    plug :put_root_layout, html: {AtelierMjWeb.Layouts, :root}
    plug :protect_from_forgery
    plug :put_secure_browser_headers
    plug :fetch_current_user
  end

  # Pages d'export lues par le navigateur de rendu des commandes (lien signé).
  pipeline :export do
    plug :accepts, ["html"]
    plug :fetch_session
    plug :put_secure_browser_headers
    plug AtelierMjWeb.Export
  end

  scope "/export", AtelierMjWeb do
    pipe_through :export

    get "/cards", ExportController, :cards
    get "/maps/:id", ExportController, :map
    get "/tokens", ExportController, :tokens
    get "/punchouts", ExportController, :punchouts
    get "/box", ExportController, :box
  end

  # Sonde de santé pour Docker / orchestrateurs.
  scope "/", AtelierMjWeb do
    get "/health", HealthController, :show
  end

  # Pages accessibles sans être connecté : uniquement la connexion.
  scope "/", AtelierMjWeb do
    pipe_through [:browser, :redirect_if_user_is_authenticated]

    get "/login", SessionController, :new
    post "/login", SessionController, :create
  end

  scope "/", AtelierMjWeb do
    pipe_through [:browser, :require_authenticated_user]

    delete "/logout", SessionController, :delete

    get "/files/maps/:id", FileController, :map
    get "/files/tokens/:id", FileController, :token
    get "/files/tokens/:id/back", FileController, :token_back
    get "/files/cards/:id", FileController, :card
    get "/files/imports/:id/pages/:page", FileController, :import_page
    get "/files/imports/:id/:key", FileController, :import_image
    get "/files/campaigns/:id/cover", FileController, :campaign_cover
    get "/files/dungeons/:id/cover", FileController, :dungeon_cover

    get "/print/maps/:id", PrintController, :map
    get "/print/sheets/:id", PrintController, :sheet
    get "/print/cards", PrintController, :cards
    get "/print/dungeons/:id", PrintController, :dungeon

    live_session :authenticated, on_mount: [{AtelierMjWeb.UserAuth, :ensure_authenticated}] do
      live "/", MapLive.Index, :index
      live "/maps/:id", MapLive.Show, :show
      live "/tokens", TokenLive.Index, :index
      live "/sheets", SheetLive.Index, :index
      live "/sheets/:id", SheetLive.Show, :show
      live "/cards", CardLive.Index, :index
      live "/cards/:id", CardLive.Show, :show
      live "/framing", FramingLive.Index, :index
      live "/campaigns", CampaignLive.Index, :index
      live "/campaigns/:id", CampaignLive.Show, :show
      live "/imports/:id", CampaignLive.Import, :show
      live "/dungeons", DungeonLive.Index, :index
      live "/dungeons/:id", DungeonLive.Show, :show
      live "/dungeons/:id/play", DungeonLive.Play, :play
      live "/account", AccountLive, :edit
    end
  end

  # Administration : création des comptes (pas d'inscription publique).
  scope "/admin", AtelierMjWeb.Admin do
    pipe_through [:browser, :require_authenticated_user, :require_admin]

    live_session :admin, on_mount: [{AtelierMjWeb.UserAuth, :ensure_admin}] do
      live "/users", UserLive, :index
    end
  end
end

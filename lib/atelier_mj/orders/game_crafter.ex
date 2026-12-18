defmodule AtelierMj.Orders.GameCrafter do
  @moduledoc """
  Client de l'API de The Game Crafter (https://www.thegamecrafter.com/api).

  Utilisé seulement pour créer un jeu dans le compte de l'utilisateur et le
  l'ouvrir dans son éditeur : achat et paiement se font sur leur site. Le mot de passe
  sert à ouvrir la session puis est oublié (jamais enregistré ni journalisé).
  """

  @behaviour AtelierMj.Orders.Printer

  @base "https://www.thegamecrafter.com/api"

  @impl true
  def login(username, password, api_key_id) do
    with {:ok, %{"id" => sid, "user_id" => uid}} <-
           post("/session", username: username, password: password, api_key_id: api_key_id) do
      {:ok, %{session_id: sid, user_id: uid, api_key_id: api_key_id}}
    end
  end

  @impl true
  def account(%{session_id: sid, user_id: uid}) do
    with {:ok, user} <- get("/user/#{uid}", session_id: sid),
         {:ok, designers} <- get("/user/#{uid}/designers", session_id: sid) do
      {:ok,
       %{
         root_folder_id: user["root_folder_id"],
         designer_ids: Enum.map(items(designers), & &1["id"])
       }}
    end
  end

  @impl true
  def products do
    with {:ok, list} <- get("/tgc/products", []), do: {:ok, items(list)}
  end

  @impl true
  def create(s, path, params), do: post(path, [session_id: s.session_id] ++ params)

  @impl true
  def update(s, path, params),
    do:
      request(
        :put,
        path,
        "application/x-www-form-urlencoded",
        URI.encode_query([session_id: s.session_id] ++ params)
      )

  @impl true
  # `fields` : paramètres en plus (`size` d'un tracé de découpe SVG, en pixels
  # à 300 ppp de la pièce qu'il découpe, ex. « 2475x3150 »).
  def upload(s, folder_id, file_path, name, fields \\ []) do
    boundary = "----atelier" <> Base.encode16(:crypto.strong_rand_bytes(12))

    fields =
      for {k, v} <- [session_id: s.session_id, folder_id: folder_id, name: name] ++ fields do
        "--#{boundary}\r\nContent-Disposition: form-data; name=\"#{k}\"\r\n\r\n#{v}\r\n"
      end

    file =
      "--#{boundary}\r\nContent-Disposition: form-data; name=\"file\"; filename=\"#{Path.basename(file_path)}\"\r\n" <>
        "Content-Type: #{mime(file_path)}\r\n\r\n"

    body = IO.iodata_to_binary([fields, file, File.read!(file_path), "\r\n--#{boundary}--\r\n"])
    request(:post, "/file", "multipart/form-data; boundary=#{boundary}", body)
  end

  defp mime(path), do: if(Path.extname(path) == ".svg", do: "image/svg+xml", else: "image/png")

  @impl true
  def find_part(s, search) do
    case get("/part", session_id: s.session_id, search: search) do
      {:ok, res} -> {:ok, res |> items() |> List.first()}
      error -> error
    end
  end

  @impl true
  def delete_game(s, id) do
    case request(
           :delete,
           "/game/#{id}?" <> URI.encode_query(session_id: s.session_id),
           nil,
           nil,
           20_000
         ) do
      {:ok, _} -> :ok
      error -> error
    end
  end

  # --- HTTP -----------------------------------------------------------------------------------

  defp items(%{"items" => items}) when is_list(items), do: items
  defp items(list) when is_list(list), do: list
  defp items(_), do: []

  # Le catalogue donne ses adresses de création avec le préfixe de l'API
  # (« /api/boxtop ») : ne pas le doubler.
  @doc false
  def url(path), do: @base <> String.replace_prefix(path, "/api/", "/")

  defp get(path, params) do
    query = if params == [], do: "", else: "?" <> URI.encode_query(params)
    request(:get, path <> query, nil, nil, 20_000)
  end

  defp post(path, params),
    do: request(:post, path, "application/x-www-form-urlencoded", URI.encode_query(params))

  defp request(method, path, type, body, timeout \\ 120_000) do
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)
    url = String.to_charlist(url(path))
    headers = [{~c"user-agent", ~c"AtelierDuMJ/0.1"}, {~c"accept", ~c"application/json"}]

    req =
      if method in [:get, :delete],
        do: {url, headers},
        else: {url, headers, String.to_charlist(type), body}

    opts = [
      timeout: timeout,
      connect_timeout: 15_000,
      ssl: [
        verify: :verify_peer,
        cacerts: :public_key.cacerts_get(),
        depth: 4,
        customize_hostname_check: [match_fun: :public_key.pkix_verify_hostname_match_fun(:https)]
      ]
    ]

    case :httpc.request(method, req, opts, body_format: :binary) do
      {:ok, {{_, status, _}, _h, resp}} ->
        decoded = Jason.decode(resp)

        case {status, decoded} do
          {s, {:ok, %{"result" => result}}} when s in 200..299 -> {:ok, result}
          {s, {:ok, result}} when s in 200..299 -> {:ok, result}
          {_, {:ok, %{"error" => %{"message" => msg}}}} -> {:error, {:tgc, msg}}
          _ -> {:error, {:http, status}}
        end

      {:error, reason} ->
        {:error, {:network, reason}}
    end
  end
end

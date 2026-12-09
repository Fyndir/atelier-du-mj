defmodule AtelierMj.HTTP do
  @moduledoc """
  Requêtes HTTP sortantes avec le client intégré à OTP (:httpc) : vérification
  TLS, délais, taille maximale de réponse. Seules les adresses publiques en
  http(s) sont acceptées (pas d'IP littérale ni de nom local).
  """

  @user_agent ~c"AtelierDuMJ/0.1 (outil personnel d'impression de cartes)"

  def get(url, opts \\ []) do
    max_bytes = Keyword.get(opts, :max_bytes, 3_000_000)
    accept = Keyword.get(opts, :accept, "*/*")

    with :ok <- check_url(url) do
      :ok = ensure_started()
      headers = [{~c"user-agent", @user_agent}, {~c"accept", String.to_charlist(accept)}]

      http_opts = [
        timeout: Keyword.get(opts, :timeout, 15_000),
        connect_timeout: 10_000,
        autoredirect: true,
        ssl: [
          verify: :verify_peer,
          cacerts: :public_key.cacerts_get(),
          depth: 4,
          customize_hostname_check: [
            match_fun: :public_key.pkix_verify_hostname_match_fun(:https)
          ]
        ]
      ]

      case :httpc.request(:get, {String.to_charlist(url), headers}, http_opts,
             body_format: :binary
           ) do
        {:ok, {{_, 200, _}, _h, body}} when byte_size(body) <= max_bytes -> {:ok, body}
        {:ok, {{_, 200, _}, _h, _}} -> {:error, :too_large}
        {:ok, {{_, 404, _}, _h, _}} -> {:error, :not_found}
        {:ok, {{_, status, _}, _h, _}} -> {:error, {:http, status}}
        {:error, reason} -> {:error, {:network, reason}}
      end
    end
  end

  @doc "Refuse les adresses non http(s), les IP littérales et les noms locaux."
  def check_url(url) do
    case URI.parse(to_string(url)) do
      %URI{scheme: s, host: host}
      when s in ["http", "https"] and is_binary(host) and host != "" ->
        cond do
          match?({:ok, _}, :inet.parse_address(String.to_charlist(host))) ->
            {:error, :invalid_url}

          host == "localhost" or not String.contains?(host, ".") ->
            {:error, :invalid_url}

          String.ends_with?(host, [".local", ".internal", ".lan"]) ->
            {:error, :invalid_url}

          true ->
            :ok
        end

      _ ->
        {:error, :invalid_url}
    end
  end

  defp ensure_started do
    {:ok, _} = Application.ensure_all_started(:inets)
    {:ok, _} = Application.ensure_all_started(:ssl)
    :ok
  end
end

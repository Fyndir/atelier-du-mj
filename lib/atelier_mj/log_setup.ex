defmodule AtelierMj.LogSetup do
  @moduledoc """
  Ajoute un journal applicatif sur fichier (avec rotation) en plus de la console.

  Activé lorsque `:log_file` est configuré (variable `LOG_FILE` en production).
  Les fichiers tournent à 10 Mo, 5 archives conservées et compressées.
  """

  @handler_id :atelier_mj_file

  def attach_file_handler do
    case Application.get_env(:atelier_mj, :log_file) do
      nil ->
        :ok

      path ->
        File.mkdir_p!(Path.dirname(path))

        formatter =
          Logger.Formatter.new(
            format: "$date $time [$level] $metadata$message\n",
            metadata: [:request_id, :user_id, :event, :map_id, :sheet_id, :token_id],
            colors: [enabled: false]
          )

        config = %{
          config: %{
            file: String.to_charlist(path),
            max_no_bytes: 10_000_000,
            max_no_files: 5,
            compress_on_rotate: true
          },
          formatter: formatter
        }

        case :logger.add_handler(@handler_id, :logger_std_h, config) do
          :ok -> :ok
          {:error, {:already_exist, _}} -> :ok
          {:error, reason} -> IO.warn("Journal fichier indisponible : #{inspect(reason)}")
        end
    end
  end
end

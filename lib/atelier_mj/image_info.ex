defmodule AtelierMj.ImageInfo do
  @moduledoc """
  Lit le type et les dimensions d'une image (PNG, JPEG, GIF, WebP) à partir de
  ses octets, sans dépendance native. Sert aussi à refuser les fichiers qui ne
  sont pas des images.
  """

  @type info :: %{
          content_type: String.t(),
          ext: String.t(),
          width: pos_integer(),
          height: pos_integer()
        }

  @spec read(Path.t()) :: {:ok, info()} | {:error, :unsupported}
  def read(path) do
    case File.read(path) do
      {:ok, bin} -> parse(bin)
      _ -> {:error, :unsupported}
    end
  end

  @spec parse(binary()) :: {:ok, info()} | {:error, :unsupported}
  def parse(<<0x89, "PNG", 0x0D, 0x0A, 0x1A, 0x0A, _len::32, "IHDR", w::32, h::32, _::binary>>),
    do: ok("image/png", "png", w, h)

  def parse(<<"GIF8", v, "a", w::little-16, h::little-16, _::binary>>) when v in [?7, ?9],
    do: ok("image/gif", "gif", w, h)

  def parse(<<"RIFF", _::32, "WEBP", rest::binary>>), do: webp(rest)

  def parse(<<0xFF, 0xD8, rest::binary>>), do: jpeg(rest)

  def parse(_), do: {:error, :unsupported}

  # --- WebP -----------------------------------------------------------------

  defp webp(
         <<"VP8 ", _size::32, _frame::24, 0x9D, 0x01, 0x2A, w::little-16, h::little-16,
           _::binary>>
       ),
       do: ok("image/webp", "webp", Bitwise.band(w, 0x3FFF), Bitwise.band(h, 0x3FFF))

  defp webp(<<"VP8L", _size::32, 0x2F, b0, b1, b2, b3, _::binary>>) do
    import Bitwise
    w = 1 + (b0 ||| (b1 &&& 0x3F) <<< 8)
    h = 1 + (b1 >>> 6 ||| b2 <<< 2 ||| (b3 &&& 0x0F) <<< 10)
    ok("image/webp", "webp", w, h)
  end

  defp webp(<<"VP8X", _size::32, _flags::32, w::little-24, h::little-24, _::binary>>),
    do: ok("image/webp", "webp", w + 1, h + 1)

  defp webp(_), do: {:error, :unsupported}

  # --- JPEG -----------------------------------------------------------------

  # Marqueurs SOF porteurs des dimensions (hors DHT/JPG/DAC).
  @sof [0xC0, 0xC1, 0xC2, 0xC3, 0xC5, 0xC6, 0xC7, 0xC9, 0xCA, 0xCB, 0xCD, 0xCE, 0xCF]

  defp jpeg(<<0xFF, 0xFF, rest::binary>>), do: jpeg(<<0xFF, rest::binary>>)

  defp jpeg(<<0xFF, marker, _len::16, _precision, h::16, w::16, _::binary>>)
       when marker in @sof,
       do: ok("image/jpeg", "jpg", w, h)

  defp jpeg(<<0xFF, marker, rest::binary>>) when marker in 0xD0..0xD9 or marker == 0x01,
    do: jpeg(rest)

  defp jpeg(<<0xFF, _marker, len::16, rest::binary>>) when len >= 2 do
    skip = len - 2

    case rest do
      <<_::binary-size(skip), next::binary>> -> jpeg(next)
      _ -> {:error, :unsupported}
    end
  end

  defp jpeg(_), do: {:error, :unsupported}

  defp ok(_type, _ext, w, h) when w <= 0 or h <= 0, do: {:error, :unsupported}
  defp ok(type, ext, w, h), do: {:ok, %{content_type: type, ext: ext, width: w, height: h}}
end

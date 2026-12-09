defmodule AtelierMj.ImageInfoTest do
  use ExUnit.Case, async: true

  alias AtelierMj.{ImageInfo, TestPNG}

  test "PNG" do
    assert {:ok, %{content_type: "image/png", width: 30, height: 20}} =
             ImageInfo.parse(TestPNG.solid(30, 20))
  end

  test "GIF" do
    assert {:ok, %{content_type: "image/gif", width: 640, height: 480}} =
             ImageInfo.parse(<<"GIF89a", 640::little-16, 480::little-16, 0, 0, 0>>)
  end

  test "JPEG (segment APP0 puis SOF0)" do
    app0 = <<0xFF, 0xE0, 16::16, "JFIF", 0, 1, 1, 0, 0, 1, 0, 1, 0, 0>>
    sof0 = <<0xFF, 0xC0, 17::16, 8, 768::16, 1024::16, 3, 0::72>>

    assert {:ok, %{content_type: "image/jpeg", width: 1024, height: 768}} =
             ImageInfo.parse(<<0xFF, 0xD8>> <> app0 <> sof0)
  end

  test "WebP étendu (VP8X)" do
    bin = <<"RIFF", 0::32, "WEBP", "VP8X", 10::little-32, 0::32, 1999::little-24, 999::little-24>>
    assert {:ok, %{content_type: "image/webp", width: 2000, height: 1000}} = ImageInfo.parse(bin)
  end

  test "refuse ce qui n'est pas une image" do
    assert {:error, :unsupported} = ImageInfo.parse("<html>pas une image</html>")
    assert {:error, :unsupported} = ImageInfo.parse(<<>>)
  end
end

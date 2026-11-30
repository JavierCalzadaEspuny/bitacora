cask "bitacora" do
  version :latest
  sha256 :no_check

  url "https://github.com/JavierCalzadaEspuny/bitacora/releases/latest/download/bitacora-macos-arm64.zip"
  name "Bitácora"
  desc "Turn local agent conversations into a Markdown diary"
  homepage "https://github.com/JavierCalzadaEspuny/bitacora"

  auto_updates false
  depends_on arch: :arm64, macos: :sonoma

  app "Bitácora.app"
end

class Leaf < Formula
  desc "Small Typora-style markdown reader and editor for macOS"
  homepage "https://github.com/JamLambCode/leaf"
  url "https://github.com/JamLambCode/leaf/archive/refs/tags/v0.1.0.tar.gz"
  sha256 "45910a6ca12918a86c22e83426a3e2ee30693f26c7611d8cb0a6ebe7ffb2bb05"
  license "MIT"
  head "https://github.com/JamLambCode/leaf.git", branch: "main"

  depends_on :macos
  depends_on macos: :monterey

  def install
    system "./build.sh", "--no-install"
    prefix.install "build/Leaf.app"
    inreplace "mac/leaf", "@APP@", "#{opt_prefix}/Leaf.app"
    bin.install "mac/leaf"
  end

  def caveats
    <<~EOS
      To copy Leaf to ~/Applications and make it the default app for .md files:
        leaf --install
      Run it again after `brew upgrade leaf`.
    EOS
  end

  test do
    assert_path_exists prefix/"Leaf.app/Contents/MacOS/Leaf"
    assert_match "#{opt_prefix}/Leaf.app", (bin/"leaf").read
  end
end

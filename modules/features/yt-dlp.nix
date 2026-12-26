{ ... }: {
  # CLI audio/video downloader (YouTube and many other sites). The nixpkgs
  # package already supplies everything the tool needs, so no extra packages
  # belong here: ffmpeg-headless (post-processing/transcoding for
  # `-x --audio-format mp3`), plus rtmpdump and atomicparsley, are prefixed to
  # the wrapper's PATH; Deno, the JavaScript runtime YouTube has required since
  # 2025.11.12, is patched into yt_dlp/utils/_jsruntime.py instead of PATH. See
  # pkgs/by-name/yt/yt-dlp/package.nix in the pinned nixpkgs.
  flake.nixosModules.yt-dlp = { pkgs, ... }: {
    environment.systemPackages = [ pkgs.yt-dlp ];
  };
}

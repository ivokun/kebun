return {
  "neovim/nvim-lspconfig",
  opts = {
    servers = {
      biome = {},
      -- installed by Nix (extraPackages), not Mason — see plugins.lua
      lua_ls = { mason = false },
      html = {},
      cssls = {},
      ts_ls = {},
      -- installed by Nix (modules/aspects/dev.nix): clang-tools, gopls
      clangd = { mason = false },
      terraformls = {},
      astro = {},
      eslint = {},
      gopls = { mason = false },
      golangci_lint_ls = {},
      pyright = {},
      elixirls = {},
      -- The system cargo is cargo (libnix) with CARGO_BACKEND=nix; its nix
      -- backend has no `cargo check`, which rust-analyzer needs to run build
      -- scripts and proc-macros. Force the legacy backend and a private
      -- target dir (a legacy build in target/ would replace the links into
      -- /nix/store that cargo (libnix) leaves there).
      rust_analyzer = {
        mason = false,
        settings = {
          ["rust-analyzer"] = {
            cargo = {
              extraEnv = { CARGO_BACKEND = "legacy" },
              targetDir = true,
            },
            check = {
              extraEnv = { CARGO_BACKEND = "legacy" },
            },
          },
        },
      },
    },
  },
}

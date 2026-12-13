-- Sigma for Neovim with nvim-treesitter: registers the tree-sitter-sigma
-- parser from this repository and the sigma filetype.
--
--   require('sigma').setup({ path = '/path/to/sigma-lang/editors/tree-sitter-sigma' })
--
-- then :TSInstall sigma. Queries are read from the grammar's queries/
-- directory, which setup() puts on the runtimepath.
local M = {}

-- the toolchain's paths (`sig env --json`): version, exe, root, lib_dir,
-- runtime, std_cache, cache, target, targets; nil without sig on PATH
function M.env()
  if M._env == nil then
    M._env = false
    if vim.fn.executable('sig') == 1 then
      local out = vim.fn.system({ 'sig', 'env', '--json' })
      local ok, t = pcall(vim.json.decode, out)
      if vim.v.shell_error == 0 and ok then M._env = t end
    end
  end
  return M._env or nil
end

function M.setup(opts)
  opts = opts or {}
  local path = opts.path
  if not path then
    local here = debug.getinfo(1, 'S').source:sub(2)
    path = vim.fn.fnamemodify(here, ':p:h:h:h:h') .. '/tree-sitter-sigma'
  end

  vim.filetype.add({ extension = { sig = 'sigma', sigs = 'sigma', sigma = 'sigma' } })

  -- queries/ must sit at <rtp>/queries/sigma/; link it there once.
  local qdir = vim.fn.stdpath('data') .. '/sigma-queries'
  local target = qdir .. '/queries/sigma'
  if vim.fn.isdirectory(target) == 0 then
    vim.fn.mkdir(qdir .. '/queries', 'p')
    vim.uv.fs_symlink(path .. '/queries', target, { dir = true })
  end
  vim.opt.runtimepath:append(qdir)

  local ok, parsers = pcall(require, 'nvim-treesitter.parsers')
  if ok then
    local configs = parsers.get_parser_configs and parsers.get_parser_configs() or parsers
    configs.sigma = {
      install_info = { url = path, files = { 'src/parser.c' }, path = path },
      filetype = 'sigma',
    }
  end
  vim.treesitter.language.register('sigma', 'sigma')

  -- file icon in trees, pickers and statuslines: a plain Σ, so no patched
  -- font is needed (nvim-web-devicons or mini.icons, whichever is present)
  local icon = { icon = 'Σ', color = '#ff6a1a', cterm_color = '202', name = 'Sigma' }
  local okd, devicons = pcall(require, 'nvim-web-devicons')
  if okd then
    devicons.set_icon({ sig = icon, sigs = icon, sigma = icon })
    if devicons.set_icon_by_filetype then devicons.set_icon_by_filetype({ sigma = 'sig' }) end
  end
  if _G.MiniIcons and MiniIcons.config then
    for _, ext in ipairs({ 'sig', 'sigs', 'sigma' }) do
      MiniIcons.config.extension[ext] = { glyph = 'Σ', hl = 'MiniIconsOrange' }
    end
    MiniIcons.config.filetype.sigma = { glyph = 'Σ', hl = 'MiniIconsOrange' }
  end

  vim.api.nvim_create_autocmd('FileType', {
    pattern = 'sigma',
    callback = function(ev)
      vim.bo[ev.buf].commentstring = '// %s'
      vim.bo[ev.buf].shiftwidth = 4
      vim.bo[ev.buf].expandtab = true
      vim.bo[ev.buf].formatprg = 'sig fmt -'
      -- gf on std::io and friends: the standard library is on 'path'
      local env = M.env()
      if env then vim.opt_local.path:append(env.lib_dir) end
      vim.bo[ev.buf].suffixesadd = '.sig,.sigs'
      vim.bo[ev.buf].includeexpr = [[substitute(v:fname,'::','/','g')]]
      pcall(vim.treesitter.start, ev.buf, 'sigma')
    end,
  })
end

return M

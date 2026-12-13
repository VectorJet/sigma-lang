" Detect Sigma source (.sig), SigScript (.sigs) and .sigma files.
au BufRead,BufNewFile *.sig,*.sigs,*.sigma setfiletype sigma

" vim-devicons (NERDTree, CtrlP, airline): a plain Σ, no patched font needed.
let g:WebDevIconsUnicodeDecorateFileNodesExtensionSymbols = get(g:, 'WebDevIconsUnicodeDecorateFileNodesExtensionSymbols', {})
for s:ext in ['sig', 'sigs', 'sigma']
  let g:WebDevIconsUnicodeDecorateFileNodesExtensionSymbols[s:ext] = 'Σ'
endfor
unlet s:ext

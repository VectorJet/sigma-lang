" Sigma file settings: // comments, four-space indentation, and the bracket
" pairs Sigma uses for calls, parameters and blocks.
setlocal commentstring=//\ %s
setlocal comments=s1:/*,mb:*,ex:*/://
setlocal suffixesadd=.sig,.sigs
setlocal shiftwidth=4
setlocal softtabstop=4
setlocal expandtab

setlocal formatprg=sig\ fmt\ -

" gf on a std module: the standard library from `sig env --json`, once
if !exists('g:sigma_lib_dir') && executable('sig')
  silent! let g:sigma_lib_dir = json_decode(system('sig env --json')).lib_dir
endif
if exists('g:sigma_lib_dir')
  execute 'setlocal path+=' . fnameescape(g:sigma_lib_dir)
endif
setlocal includeexpr=substitute(substitute(v:fname,'^std::','std/',''),'::','/','g')

let b:undo_ftplugin = 'setlocal commentstring< comments< suffixesadd< shiftwidth< softtabstop< expandtab< formatprg< path< includeexpr<'

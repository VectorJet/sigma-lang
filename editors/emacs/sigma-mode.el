;;; sigma-mode.el --- Sigma language mode (syntax highlighting)  -*- lexical-binding: t; -*-

;; Keywords: languages, sigma
;; Package-Requires: ((emacs "27.1"))

;;; Commentary:

;; A major mode for Sigma (.sig, .sigs, .sigma) files: font-lock
;; highlighting for comments, strings, numbers, keywords, types and
;; definitions.  Highlighting follows
;; editors/vscode/syntaxes/sigma.tmLanguage.json and deliberately stops
;; there; there is no language server integration yet.
;;
;; Install by adding this directory to `load-path' and loading the file, or
;; with `(require 'sigma-mode)' followed by `(add-to-list 'auto-mode-alist
;; '("\\.sigs?\\'" . sigma-mode))' (the mode adds the association itself).

;;; Code:

(defgroup sigma nil
  "Sigma language support."
  :group 'languages)

(defcustom sigma-indent-offset 4
  "Number of spaces for each indentation step in `sigma-mode'."
  :type 'integer
  :safe #'integerp
  :group 'sigma)

(defconst sigma--keywords
  '("if" "elif" "else" "match" "limit" "return" "break" "continue"
    "guard" "halt" "resume" "over" "use" "until" "in" "to" "where")
  "Control-flow and import keywords of Sigma.")

(defconst sigma--storage
  '("func" "op" "store" "union" "errset" "type" "effect" "closure"
    "complex" "matrix" "tensor" "foreign" "expr" "mut" "set" "const")
  "Declaration keywords of Sigma.")

(defconst sigma--modifiers
  '("export" "public" "private" "pure" "readonly" "isolated" "noescape"
    "inout" "own" "unsafe" "comptime" "mode")
  "Visibility, ownership and effect modifiers.")

(defconst sigma--contextual
  '("caps" "constraint" "defaults" "defer" "derive" "env" "errdefer"
    "eval" "from" "interface" "internc" "inv" "invariant" "link" "on"
    "onerror" "packed" "post" "pre" "pred" "predicate" "reverse"
    "section" "should_fail" "skip" "step" "swap" "syntax" "take"
    "targets" "test" "timeline" "timeout" "wrt" "zork")
  "Contextual words that introduce a Sigma construct.")

(defconst sigma--types
  '("int" "u1" "float" "byte" "bit" "bool" "char" "str" "cstr" "ptr"
    "rawptr" "voidptr" "slice" "rawslice" "array" "tuple" "void" "any"
    "num" "word" "logical" "container" "callable" "aggregate" "structype"
    "optype" "variable" "sym" "usize" "isize"
    "i8" "i16" "i32" "i64" "i128" "u8" "u16" "u32" "u64" "u128" "f32" "f64")
  "Built-in type names.")

(defconst sigma--constants
  '("true" "false" "null" "infty")
  "Literal constants.")

(defvar sigma-mode-syntax-table
  (let ((table (make-syntax-table prog-mode-syntax-table)))
    ;; // line comments and /* */ block comments
    (modify-syntax-entry ?/ ". 124b" table)
    (modify-syntax-entry ?* ". 23" table)
    (modify-syntax-entry ?\n "> b" table)
    (modify-syntax-entry ?\" "\"" table)
    (modify-syntax-entry ?' "\"" table)
    (modify-syntax-entry ?\\ "\\" table)
    (modify-syntax-entry ?_ "_" table)
    (modify-syntax-entry ?% "." table)
    table)
  "Syntax table for `sigma-mode'.")

(defconst sigma-font-lock-keywords
  `(;; @attribute and @intrinsic names
    ("@[A-Za-z_][A-Za-z0-9_]*" 0 font-lock-preprocessor-face)
    ;; numbers: radix prefixes, floats with an exponent, decimals
    ("\\_<0[xX][0-9A-Fa-f][0-9A-Fa-f_]*\\_>" 0 font-lock-constant-face)
    ("\\_<0[oO][0-7][0-7_]*\\_>" 0 font-lock-constant-face)
    ("\\_<0[bB][01][01_]*\\_>" 0 font-lock-constant-face)
    ("\\_<[0-9][0-9_]*\\.[0-9][0-9_]*\\(?:[eE][+-]?[0-9][0-9_]*\\)?\\_>"
     0 font-lock-constant-face)
    ("\\_<[0-9][0-9_]*[eE][+-]?[0-9][0-9_]*\\_>" 0 font-lock-constant-face)
    ("\\_<[0-9][0-9_]*\\_>" 0 font-lock-constant-face)
    ;; definitions: func/op name, store/union/... name, const name
    ("\\_<\\(?:func\\|op\\)[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1 font-lock-function-name-face)
    ("\\_<\\(?:store\\|union\\|errset\\|type\\|interface\\|constraint\\)[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1 font-lock-type-face)
    ("\\_<\\(?:const\\)[ \t]+\\([A-Za-z_][A-Za-z0-9_]*\\)"
     1 font-lock-constant-face)
    ;; declaration words
    (,(regexp-opt sigma--storage 'symbols) . font-lock-type-face)
    (,(regexp-opt sigma--modifiers 'symbols) . font-lock-builtin-face)
    (,(regexp-opt sigma--keywords 'symbols) . font-lock-keyword-face)
    (,(regexp-opt sigma--contextual 'symbols) . font-lock-keyword-face)
    (,(regexp-opt sigma--types 'symbols) . font-lock-type-face)
    (,(regexp-opt sigma--constants 'symbols) . font-lock-constant-face)
    ;; a capitalised name is a type; SCREAMING_CASE is a constant
    ("\\_<[A-Z][A-Za-z0-9_]*\\_>" 0 font-lock-type-face)
    ("\\_<[A-Z][A-Z0-9_]\\{1,\\}\\_>" 0 font-lock-constant-face)
    ;; a call is name[ (brackets are Sigma's call syntax)
    ("\\_<[a-z_][A-Za-z0-9_]*\\_>[ \t]*\\[" 0 font-lock-function-name-face)))
  "Font-lock keywords for `sigma-mode'.")

;;;###autoload
(define-derived-mode sigma-mode prog-mode "Σ"
  "Major mode for editing Sigma source files."
  :syntax-table sigma-mode-syntax-table
  (setq-local comment-start "// ")
  (setq-local comment-end "")
  (setq-local comment-start-skip "//+[ \t]*")
  (setq-local indent-tabs-mode nil)
  (setq-local tab-width sigma-indent-offset)
  (setq-local font-lock-defaults
              '(sigma-font-lock-keywords nil nil nil nil
                (font-lock-syntactic-face-function
                 . (lambda (state)
                     (if (nth 3 state) font-lock-string-face
                       font-lock-comment-face))))))

;; The toolchain's paths, from `sig env --json': an alist with version, exe,
;; root, lib_dir, runtime, std_cache, cache, target and targets (nil without
;; sig on PATH).  Read once per session.
(defvar sigma--env 'unset)
(defun sigma-env ()
  "Return the Sigma toolchain's `sig env --json' as an alist, or nil."
  (when (eq sigma--env 'unset)
    (setq sigma--env
          (when (executable-find "sig")
            (ignore-errors
              (json-parse-string
               (with-output-to-string
                 (with-current-buffer standard-output
                   (call-process "sig" nil t nil "env" "--json")))
               :object-type 'alist)))))
  sigma--env)

(defun sigma-find-module (module)
  "Visit the source of MODULE, a path like std::io, in the standard library."
  (interactive "sModule: ")
  (let* ((lib (alist-get 'lib_dir (sigma-env)))
         (rel (replace-regexp-in-string "::" "/" module))
         (file (seq-find #'file-exists-p
                         (list (expand-file-name (concat rel ".sig") lib)
                               (expand-file-name (concat rel "/mod.sig") lib)
                               (expand-file-name rel lib)))))
    (if file (find-file file) (user-error "No module %s under %s" module lib))))

(defun sigma-format-buffer ()
  "Reformat the buffer with `sig fmt -'."
  (interactive)
  (let ((p (point)))
    (shell-command-on-region (point-min) (point-max) "sig fmt -" nil t)
    (goto-char p)))

;;;###autoload
(add-to-list 'auto-mode-alist '("\\.sigs?\\'" . sigma-mode))
;;;###autoload
(add-to-list 'auto-mode-alist '("\\.sigma\\'" . sigma-mode))

;; nerd-icons (doom-modeline, dired, treemacs): Σ in Sigma orange.
(with-eval-after-load 'nerd-icons
  (dolist (ext '("sig" "sigs" "sigma"))
    (add-to-list 'nerd-icons-extension-icon-alist
                 (list ext (lambda (&rest _) (propertize "Σ" 'face '(:foreground "#ff6a1a")))))))

(provide 'sigma-mode)
;;; sigma-mode.el ends here

;; minimax-agent-pkg.el --- description automatically generated.
(cl-eval-when (compile load eval)
  (require 'package)
  (unless (package-built-in-p 'cl-lib)
    (when (package-installed-p 'cl-lib)
      (load "cl-lib"))
    (add-to-list 'load-path (expand-file-name ".." (file-name-directory (or load-file-name
                                                                              (locate-library "cl-lib"))))))

(provide 'minimax-agent-pkg)
;; Local Variables:
;; no-byte-compile: t
;; End:
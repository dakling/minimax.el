;;; install.el --- Installation script for MiniMax Agent  -*- lexical-binding: t -*-

;; This is an automated installation script for MiniMax Agent.
;; It can be used to install the package directly from the source files.

;; Usage:
;; emacs --batch -l install.el

;; The script will:
;; 1. Compile the package
;; 2. Install it to the appropriate location
;; 3. Generate installation instructions

(message "MiniMax Agent Installation Script")
(message "==================================")

(let* ((src-file "minimax-agent.el")
       (dest-dir (expand-file-name "site-lisp/" user-emacs-directory))
       (dest-file (expand-file-name src-file dest-dir))
       (pkg-file "minimax-agent-pkg.el"))
  
  ;; Create destination directory
  (message "Creating destination directory: %s" dest-dir)
  (make-directory dest-dir t)
  
  ;; Copy source files
  (message "Copying %s to %s" src-file dest-dir)
  (copy-file src-file dest-file t)
  
  (when (file-exists-p pkg-file)
    (message "Copying %s to %s" pkg-file dest-dir)
    (copy-file pkg-file (expand-file-name pkg-file dest-dir) t))
  
  ;; Byte compile if Emacs supports it
  (when (fboundp 'byte-compile-file)
    (message "Compiling %s..." src-file)
    (condition-case err
        (byte-compile-file dest-file)
      (error
       (message "Warning: Compilation failed: %s" err)
       (message "Continuing with uncompiled version..."))))
  
  ;; Generate configuration
  (message "")
  (message "Installation Complete!")
  (message "=====================")
  (message "")
  (message "Add the following to your ~/.emacs or ~/.emacs.d/init.el:")
  (message "")
  (message "(add-to-list 'load-path \"%s\")" dest-dir)
  (message "(require 'minimax-agent)")
  (message "(minimax-agent-mode 1)")
  (message "")
  (message "Don't forget to set your MiniMax API key:")
  (message "(setq minimax-agent-api-key \"your-api-key-here\")")
  (message "")
  (message "For more information, see README.org"))

;; Exit successfully
(kill-emacs 0)
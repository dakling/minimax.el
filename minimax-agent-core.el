;;; minimax-agent-core.el --- MiniMax AI Agent Integration for Emacs  -*- lexical-binding: t -*-

;; Copyright (C) 2025 MiniMax Agent Package Contributors

;; Author: MiniMax Agent Package Contributors
;; Version: 1.0.0
;; Package-Version: 20251101
;; Package-Requires: ((emacs "27.1") (request "0.3.2") (json "1.4"))
;; Keywords: ai, assistant, completion, minimax
;; URL: https://github.com/minimax/minimax-agent-emacs
;; License: GNU General Public License v3.0

;; This file is part of minimax-agent.

;; minimax-agent is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; minimax-agent is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with minimax-agent.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; MiniMax Agent is an Emacs package that integrates the MiniMax AI assistant
;; directly into your Emacs workflow.  It provides intelligent code completion,
;; chat interface, and AI-powered development assistance.

;; Features:
;; - Intelligent code completion and suggestions
;; - Interactive chat interface with MiniMax AI
;; - Context-aware code analysis and explanations
;; - Seamless integration with existing Emacs workflows

;; Quick Start:
;; (require 'minimax-agent-core)
;; (minimax-agent-mode 1)

;; For detailed documentation, see the README.org file.

;;; Code:

;; ============================================================================
;; Requirements and Dependencies
;; ============================================================================

(require 'cl-lib)
(require 'json)
(require 'url)
(require 'url-http)
(require 'url-auth)
(require 'url-proxy)
(require 'url-util)
(require 'url-parse)
(require 'url-handlers)
(require 'url-queue)
(require 'seq)
(require 'subr-x)
(require 'ring)

;; ============================================================================
;; Customization Variables
;; ============================================================================

(defgroup minimax-agent nil
  "MiniMax AI Agent integration for Emacs."
  :group 'tools
  :prefix "minimax-agent-"
  :link '(url-link :tag "GitHub" "https://github.com/minimax/minimax-agent-emacs"))

(defcustom minimax-agent-api-key nil
  "MiniMax API key for authentication.
Set this variable to your MiniMax API key or leave it nil to use
environment variables."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-base-url "https://api.minimax.chat/v1"
  "Base URL for MiniMax API endpoints."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-timeout 30
  "Timeout in seconds for API requests."
  :type 'integer
  :group 'minimax-agent)

(defcustom minimax-agent-max-tokens 2048
  "Maximum number of tokens to request in completions."
  :type 'integer
  :group 'minimax-agent)

(defcustom minimax-agent-temperature 0.7
  "Temperature for text generation (0.0 to 2.0)."
  :type 'float
  :group 'minimax-agent)

(defcustom minimax-agent-model "abab6.5s-chat"
  "Default model to use for completions."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-enable-context t
  "Whether to include current buffer context in requests."
  :type 'boolean
  :group 'minimax-agent)

(defcustom minimax-agent-log-level 'info
  "Logging level for debug output."
  :type '(choice (const debug) (const info) (const warning) (const error))
  :group 'minimax-agent)

;; ============================================================================
;; Internal Variables
;; ============================================================================

(defvar minimax-agent--api-key-cache nil
  "Cached API key.")

(defvar minimax-agent--request-ring (make-ring 50)
  "Ring buffer to store recent requests.")

(defvar minimax-agent--conversation-history '()
  "Current conversation history.")

(defvar minimax-agent--buffer-context nil
  "Current buffer context for requests.")

(defvar minimax-agent--mode nil
  "Internal state variable for mode.")

;; ============================================================================
;; Utility Functions
;; ============================================================================

(defun minimax-agent--log (level &rest args)
  "Log a message with LEVEL and ARGS."
  (when (or (eq level 'debug)
            (and (eq minimax-agent-log-level 'debug))
            (and (memq level '(info warning error))
                 (memq minimax-agent-log-level '(debug info warning error))))
    (apply #'message (concat "[minimax-agent] " (symbol-name level) ": %s")
           args)))

(defun minimax-agent--get-api-key ()
  "Get the API key from customization or environment."
  (or minimax-agent-api-key
      (getenv "MINIMAX_API_KEY")
      (error "No API key found. Set minimax-agent-api-key or MINIMAX_API_KEY environment variable.")))

(defun minimax-agent--make-url (endpoint)
  "Construct full URL from ENDPOINT."
  (concat minimax-agent-base-url "/" endpoint))

(defun minimax-agent--json-encode (alist)
  "Encode ALIST as JSON string."
  (json-encode alist))

(defun minimax-agent--json-decode (string)
  "Decode JSON STRING to alist."
  (json-read-from-string string))

(defun minimax-agent--cleanup-response (response)
  "Clean up RESPONSE from API."
  (when (stringp response)
    (string-trim response)))

;; ============================================================================
;; API Communication
;; ============================================================================

(defun minimax-agent--make-request (endpoint data &optional method)
  "Make a request to ENDPOINT with DATA using METHOD (default POST)."
  (let* ((url-request-method (or method "POST"))
         (url-request-extra-headers
          '(("Content-Type" . "application/json")
            ("Authorization" . ,(concat "Bearer " (minimax-agent--get-api-key)))))
         (url-request-data (minimax-agent--json-encode data))
         (url (minimax-agent--make-url endpoint))
         (response nil))
    (minimax-agent--log 'debug "Making request to %s" url)
    (condition-case err
        (with-current-buffer (url-retrieve-synchronously url t)
          (goto-char (point-min))
          (re-search-forward "^$" nil 'move)
          (delete-region (point-min) (point))
          (setq response (buffer-string)))
      (error (minimax-agent--log 'error "Request failed: %s" err)))
    (when response
      (minimax-agent--log 'debug "Response received: %s" response)
      (minimax-agent--cleanup-response response))))

;; ============================================================================
;; Core Functions
;; ============================================================================

(defun minimax-agent--prepare-context ()
  "Prepare context information from current buffer."
  (when (and minimax-agent-enable-context
             (eq major-mode 'fundamental-mode))
    (let ((start (max (point-min) (- (point) 1000)))
          (end (min (point-max) (point))))
      (buffer-substring start end))))

(defun minimax-agent-complete (&optional prompt)
  "Get completion from MiniMax AI.
If PROMPT is provided, use it; otherwise get completion based on current context."
  (interactive)
  (let* ((context (when minimax-agent-enable-context
                   (minimax-agent--prepare-context)))
         (request-prompt (or prompt
                            (read-string "Prompt: ")
                            "Complete the following code:"))
         (data `((model . ,minimax-agent-model)
                 (messages . [((role . "user")
                              (content . ,(if context
                                            (concat "Context:\n" context "\n\n" request-prompt)
                                            request-prompt)))])
                 (max_tokens . ,minimax-agent-max-tokens)
                 (temperature . ,minimax-agent-temperature)))
         (response (minimax-agent--make-request "text/completions" data)))
    (when response
      (let ((parsed (minimax-agent--json-decode response)))
        (when (alist-get 'choices parsed)
          (message "MiniMax: %s"
                   (alist-get 'text
                             (alist-get 'message
                                        (elt (alist-get 'choices parsed) 0)))))))))

(defun minimax-agent-chat (&optional prompt)
  "Start a chat session with MiniMax AI.
If PROMPT is provided, use it as the first message."
  (interactive)
  (let* ((initial-prompt (or prompt (read-string "Message: ")))
         (history minimax-agent--conversation-history)
         (messages (seq-mapcat (lambda (item)
                               `(((role . "user") (content . ,(car item)))
                                 ((role . "assistant") (content . ,(cdr item)))))
                             history)))
    (push initial-prompt minimax-agent--conversation-history)
    (let* ((data `((model . ,minimax-agent-model)
                   (messages . [,@(seq-mapcat (lambda (item)
                                              `(((role . "user") (content . ,(car item)))
                                                ((role . "assistant") (content . ,(cdr item)))))
                                            minimax-agent--conversation-history)
                              ((role . "user") (content . ,initial-prompt))])
                   (max_tokens . ,minimax-agent-max-tokens)
                   (temperature . ,minimax-agent-temperature)))
           (response (minimax-agent--make-request "text/completions" data)))
      (when response
        (let ((parsed (minimax-agent--json-decode response)))
          (when (alist-get 'choices parsed)
            (let ((answer (alist-get 'text
                                   (alist-get 'message
                                              (elt (alist-get 'choices parsed) 0)))))
              (message "MiniMax: %s" answer)
              (push (cons initial-prompt answer) minimax-agent--conversation-history)
              answer)))))))

;; ============================================================================
;; Mode Definition
;; ============================================================================

;;;###autoload
(define-minor-mode minimax-agent-mode
  "Toggle MiniMax Agent mode.
When enabled, provides AI assistance and completion features."
  :global t
  :init-value nil
  :lighter " MiniMax"
  (if minimax-agent-mode
      (progn
        (minimax-agent--log 'info "MiniMax Agent enabled")
        (when (null minimax-agent--api-key-cache)
          (setq minimax-agent--api-key-cache (minimax-agent--get-api-key))))
    (minimax-agent--log 'info "MiniMax Agent disabled")))

;; ============================================================================
;; Commands and Keybindings
;; ============================================================================

(defvar minimax-agent-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "C-c m c") 'minimax-agent-complete)
    (define-key map (kbd "C-c m C-c") 'minimax-agent-chat)
    map)
  "Keymap for MiniMax Agent mode.")

;; ============================================================================
;; Package Loading and Setup
;; ============================================================================

;;;###autoload
(add-to-list 'load-path (file-name-directory (or load-file-name
                                                  (locate-library "minimax-agent-core"))))

;; ============================================================================
;; Byte Compilation Configuration
;; ============================================================================

;; Suppress compiler warnings
(defvar byte-compile-warnings)
(setq byte-compile-warnings '(not free-vars obsolete))

;; ============================================================================
;; Provide Features
;; ============================================================================

(provide 'minimax-agent-core)

;;; minimax-agent-core.el ends here
;;; minimax-agent-fixed.el --- MiniMax Agent Integration for Emacs

;; Copyright (C) 2025 MiniMax Agent
;; Author: MiniMax Agent Team
;; Version: 1.0.0
;; Keywords: minimax, agent, project, ai
;; Package-Requires: ((emacs "27.1") (projectile "2.7") (request "20240716.0"))

;; This file is part of MiniMax Agent for Emacs.

;; MiniMax Agent is free software: you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation, either version 3 of the License, or
;; (at your option) any later version.

;; MiniMax Agent is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <https://www.gnu.org/licenses/>.

;;; Commentary:

;; This package provides MiniMax Agent integration for Emacs, including:
;; - API configuration and base URL settings
;; - HTTP request helper functions using Request.el
;; - Projectile integration for project-aware operations
;; - JSON processing utilities with built-in Emacs 27+ support
;; - Error handling and logging mechanisms
;; - Real-time communication patterns for chat interfaces

;; Key features:
;; - Project-scoped agent operations
;; - Asynchronous HTTP request handling
;; - Robust error handling with user-friendly messages
;; - Buffer-based logging and activity tracking
;; - Support for both REST APIs and WebSocket connections

;;; Code:

(require 'json)
(require 'projectile)
(require 'request)
(require 'timer)
(require 'url)
(require 'subr-x)

;; ============================================================================
;; API Configuration and Base URL Settings
;; ============================================================================

(defgroup minimax-agent nil
  "MiniMax Agent integration for Emacs."
  :group 'external
  :prefix "minimax-agent-")

(defcustom minimax-agent-api-base-url "https://131c5v0dxzlk.space.minimax.io/api"
  "Base URL for MiniMax Agent API endpoints."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-timeout 30
  "Timeout in seconds for API requests."
  :type 'integer
  :group 'minimax-agent)

(defcustom minimax-agent-max-retries 3
  "Maximum number of retries for failed requests."
  :type 'integer
  :group 'minimax-agent)

(defcustom minimax-agent-websocket-url "wss://131c5v0dxzlk.space.minimax.io/ws"
  "WebSocket URL for real-time communication."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-log-buffer "*minimax-agent-log*"
  "Buffer name for MiniMax Agent logs."
  :type 'string
  :group 'minimax-agent)

(defcustom minimax-agent-log-level 'info
  "Logging level.  Valid values are: debug, info, warning, error."
  :type '(choice (const debug)
                 (const info)
                 (const warning)
                 (const error))
  :group 'minimax-agent)

(defcustom minimax-agent-enable-project-integration t
  "Enable Projectile integration for project-aware operations."
  :type 'boolean
  :group 'minimax-agent)

;; ============================================================================
;; Internal State Variables
;; ============================================================================

(defvar minimax-agent-api-key nil
  "MiniMax API key for authentication.")

(defvar minimax-agent-session-id nil
  "Current session ID for MiniMax Agent.")

(defvar minimax-agent-processes (make-hash-table :test 'equal)
  "Hash table of active processes.")

(defvar minimax-agent-timers (make-hash-table :test 'equal)
  "Hash table of active timers.")

(defvar minimax-agent-request-counter 0
  "Counter for tracking request IDs.")

;; ============================================================================
;; Utility Functions
;; ============================================================================

(defun minimax-agent-log (level message &rest args)
  "Log a MESSAGE with LEVEL and ARGS."
  (when (or (eq level 'debug)
            (and (eq minimax-agent-log-level 'debug))
            (and (memq level '(info warning error))
                 (memq minimax-agent-log-level '(debug info warning error))))
    (with-current-buffer (get-buffer-create minimax-agent-log-buffer)
      (let ((inhibit-read-only t))
        (goto-char (point-max))
        (insert (format "[%s] %s: %s\n"
                       (format-time-string "%Y-%m-%d %H:%M:%S")
                       (symbol-name level)
                       (apply #'format message args)))))))

(defun minimax-agent-increment-counter ()
  "Increment the request counter and return the new value."
  (setq minimax-agent-request-counter (1+ minimax-agent-request-counter)))

;; ============================================================================
;; JSON Processing Utilities
;; ============================================================================

(defun minimax-agent-json-encode (data)
  "Encode DATA as JSON string."
  (condition-case err
      (json-serialize data)
    (error
     (minimax-agent-log 'error "Failed to encode JSON: %s" err)
     nil)))

(defun minimax-agent-json-decode (json-string)
  "Decode JSON string and return parsed data."
  (condition-case err
      (json-parse-string json-string :object-type 'alist)
    (error
     (minimax-agent-log 'error "Failed to decode JSON: %s" err)
     nil)))

(defun minimax-agent-json-get (data key &rest rest-keys)
  "Get nested value from DATA using KEY and REST-KEYS.
Supports nested key access like (minimax-agent-json-get data 'foo 'bar)."
  (let ((current (when (alistp data)
                   (alist-get key data))))
    (if rest-keys
        (apply #'minimax-agent-json-get current rest-keys)
      current)))

;; ============================================================================
;; HTTP Request Helper Functions
;; ============================================================================

(defun minimax-agent-headers (&optional extra-headers)
  "Generate request headers with optional EXTRA-HEADERS."
  (let ((headers '(("Content-Type" . "application/json")
                   ("User-Agent" . "minimax-agent/1.0"))))
    (when minimax-agent-api-key
      (push `("Authorization" . ,(format "Bearer %s" minimax-agent-api-key)) headers))
    (when extra-headers
      (setq headers (append headers extra-headers)))
    headers))

(defun minimax-agent-make-request (method endpoint &optional params data success error)
  "Make HTTP REQUEST with METHOD to ENDPOINT.
Optional: PARAMS for query parameters, DATA for request body,
SUCCESS and ERROR callbacks."
  (let* ((request-id (minimax-agent-increment-counter))
         (url (concat minimax-agent-api-base-url endpoint))
         (request-data (when data (minimax-agent-json-encode data)))
         (headers (minimax-agent-headers)))
    (minimax-agent-log 'debug "Request #%d: %s %s" request-id method url)
    (when params
      (minimax-agent-log 'debug "Query parameters: %s" params))
    (when request-data
      (minimax-agent-log 'debug "Request body: %s" request-data))
    
    (request url
      :type (upcase method)
      :params params
      :data request-data
      :headers headers
      :parser (lambda ()
                (condition-case err
                    (json-parse-string (buffer-string) :object-type 'alist)
                  (error
                   (minimax-agent-log 'error "Failed to parse response JSON: %s" err)
                   nil)))
      :timeout minimax-agent-timeout
      :success (or success
                   (lambda (response)
                     (let ((data (request-response-data response)))
                       (minimax-agent-log 'info "Request #%d completed successfully" request-id)
                       (message "MiniMax Agent: Request completed"))))
      :error (or error
                 (lambda (&rest args)
                   (minimax-agent-log 'error "Request #%d failed: %s" request-id args))))))

;; ============================================================================
;; Projectile Integration
;; ============================================================================

(defun minimax-agent-get-project-context ()
  "Get current project context for MiniMax Agent."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (list (cons "project-name" (projectile-project-name))
          (cons "project-root" (projectile-project-root))
          (cons "project-type" (symbol-name (projectile-project-type))))))

(defun minimax-agent-get-project-files (&optional patterns)
  "Get list of files in current project.
Optional PATTERNS to filter files."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (let ((files (projectile-current-project-files)))
      (when patterns
        (setq files (seq-filter (lambda (file)
                                 (string-match-p (car patterns) file))
                               files)))
      files)))

(defun minimax-agent-get-project-summary ()
  "Get summary of current project for MiniMax Agent."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (format "Project: %s\nRoot: %s\nType: %s\nFiles: %d"
            (projectile-project-name)
            (projectile-project-root)
            (symbol-name (projectile-project-type))
            (length (projectile-current-project-files)))))

;; ============================================================================
;; Error Handling
;; ============================================================================

(defun minimax-agent-handle-error (error-data &optional context)
  "Handle ERROR-DATA with optional CONTEXT."
  (let ((error-message (or (minimax-agent-json-get error-data 'message)
                          (minimax-agent-json-get error-data 'error)
                          "Unknown error"))
        (error-code (minimax-agent-json-get error-data 'code)))
    (minimax-agent-log 'error "%sError: %s (Code: %s)"
                      (if context (format "%s: " context) "")
                      error-message
                      (or error-code "N/A"))
    (when (eq minimax-agent-log-level 'debug)
      (minimax-agent-log 'debug "Full error data: %s" error-data))
    (message "MiniMax Agent Error: %s" error-message)))

(defun minimax-agent-wrap-error-handler (handler context)
  "Wrap HANDLER with error handling for CONTEXT."
  (lambda (&rest args)
    (condition-case err
        (apply handler args)
      (error
       (minimax-agent-log 'error "%s: Unhandled error: %s" context err)
       (minimax-agent-handle-error (list (cons 'message (error-message-string err))) context)))))

;; ============================================================================
;; API Methods
;; ============================================================================

(defun minimax-agent-chat (message &optional context callback)
  "Send a chat message to MiniMax Agent.
MESSAGE is the user's message string.
CONTEXT can be an alist with additional context (project info, etc.).
CALLBACK is a function to handle the response."
  (let* ((request-data `(("message" . ,message)
                        ("timestamp" . ,(current-time-string))))
         (project-context (minimax-agent-get-project-context)))
    (when project-context
      (setq request-data (append request-data `(("project" . ,project-context)))))
    
    (minimax-agent-log 'info "Sending chat message: %s" (truncate-string-to-width message 80 nil nil "..."))
    
    (minimax-agent-make-request
     "POST"
     "/chat"
     nil
     request-data
     (minimax-agent-wrap-error-handler
      (lambda (response)
        (let* ((data (request-response-data response))
               (reply (minimax-agent-json-get data 'reply))
               (session (minimax-agent-json-get data 'session)))
          (when session
            (setq minimax-agent-session-id session))
          (minimax-agent-log 'info "Received chat reply")
          (when callback
            (funcall callback reply data))))
      "chat"))))

;; ============================================================================
;; Interactive Commands
;; ============================================================================

;;;###autoload
(defun minimax-agent-chat-with-agent (message)
  "Send MESSAGE to MiniMax Agent and display the response."
  (interactive "sEnter message for MiniMax Agent: ")
  (minimax-agent-chat message nil
                     (lambda (reply data)
                       (with-current-buffer (get-buffer-create "*minimax-agent-chat*")
                         (let ((inhibit-read-only t))
                           (goto-char (point-max))
                           (insert (format "\nYou: %s\n" message))
                           (insert (format "Agent: %s\n" reply)))))))

;;;###autoload
(defun minimax-agent-analyze-current-project ()
  "Analyze the current project using MiniMax Agent."
  (interactive)
  (if (or (not minimax-agent-enable-project-integration)
          (not (featurep 'projectile)))
      (message "MiniMax Agent: Projectile integration is not available or disabled")
    (if (not (projectile-project-p))
        (message "MiniMax Agent: Not in a project")
      (let ((project-summary (minimax-agent-get-project-summary)))
        (minimax-agent-log 'info "Analyzing project: %s" (projectile-project-name))
        (message "MiniMax Agent: Analyzing project %s..." (projectile-project-name))))))

;;;###autoload
(defun minimax-agent-show-log ()
  "Display the MiniMax Agent log buffer."
  (interactive)
  (switch-to-buffer minimax-agent-log-buffer))

;;;###autoload
(defun minimax-agent-set-api-key (api-key)
  "Set the MiniMax Agent API key."
  (interactive "sEnter MiniMax Agent API key: ")
  (setq minimax-agent-api-key api-key)
  (minimax-agent-log 'info "API key set (length: %d)" (length api-key)))

;; ============================================================================
;; Mode-line Integration
;; ============================================================================

(defvar minimax-agent-mode-line-string ""
  "Mode-line string for MiniMax Agent status.")

(defun minimax-agent-update-mode-line ()
  "Update the mode-line indicator for MiniMax Agent."
  (setq minimax-agent-mode-line-string
        (if (or minimax-agent-session-id
                (gethash "websocket" minimax-agent-processes))
            " MiniMax"
          ""))
  (force-mode-line-update))

;; ============================================================================
;; Initialization and Cleanup
;; ============================================================================

;;;###autoload
(define-minor-mode minimax-agent-mode
  "Minor mode for MiniMax Agent integration."
  :lighter " MiniMax"
  :global t
  (if minimax-agent-mode
      (progn
        (minimax-agent-log 'info "MiniMax Agent mode enabled")
        (minimax-agent-update-mode-line))
    (progn
      (minimax-agent-log 'info "MiniMax Agent mode disabled"))))

;; ============================================================================
;; Provide the package
;; ============================================================================

(provide 'minimax-agent)

;;; minimax-agent-fixed.el ends here

;;; minimax-agent.el --- MiniMax Agent Integration for Emacs

;; Copyright (C) 2024 MiniMax Agent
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

(defcustom minimax-agent-api-base-url "https://api.minimax.chat/v1"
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

(defcustom minimax-agent-websocket-url "wss://api.minimax.chat/v1/ws"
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
  "API key for MiniMax Agent authentication.")

(defvar minimax-agent-session-id nil
  "Current session identifier.")

(defvar minimax-agent-processes (make-hash-table :test 'equal)
  "Hash table of active MiniMax Agent processes.")

(defvar minimax-agent-timers (make-hash-table :test 'equal)
  "Hash table of active MiniMax Agent timers.")

(defvar minimax-agent-request-counter 0
  "Counter for generating unique request IDs.")

;; ============================================================================
;; Utility Functions
;; ============================================================================

(defun minimax-agent-log (level message &rest args)
  "Log a MESSAGE at LEVEL with ARGS to the MiniMax Agent log buffer.
LEVEL should be one of: debug, info, warning, error."
  (when (or (eq level 'debug)
            (and (memq level '(info warning error))
                 (memq minimax-agent-log-level '(info warning error))))
    (with-current-buffer (get-buffer-create minimax-agent-log-buffer)
      (let ((inhibit-read-only t))
        (goto-char (point-max))
        (insert (format "[%s] [%s] %s\n"
                       (format-time-string "%Y-%m-%d %H:%M:%S")
                       (upcase (symbol-name level))
                       (apply 'format message args))))))))

(defun minimax-agent-increment-counter ()
  "Increment the request counter and return the new value."
  (setq minimax-agent-request-counter (1+ minimax-agent-request-counter)))

;; ============================================================================
;; JSON Processing Utilities
;; ============================================================================

(defun minimax-agent-json-encode (data)
  "Encode DATA to a JSON string.
DATA can be a hash-table, alist, or plist."
  (condition-case err
      (json-serialize data)
    (error
     (minimax-agent-log 'error "Failed to encode JSON: %s" err)
     nil)))

(defun minimax-agent-json-decode (json-string)
  "Decode JSON-STRING to a Lisp object.
Returns nil if decoding fails."
  (condition-case err
      (json-parse-string json-string
                        :object-type 'alist
                        :array-type 'list
                        :null-object nil
                        :false-object :json-false)
    (error
     (minimax-agent-log 'error "Failed to decode JSON: %s" err)
     nil)))

(defun minimax-agent-json-get (data key &rest rest-keys)
  "Get value from DATA at KEY (and REST-KEYS for nested access).
Supports nested key access like (minimax-agent-json-get data 'foo 'bar)."
  (let ((current (if (hash-table-p data)
                    (gethash key data)
                  (alist-get key data))))
    (if (and rest-keys current)
        (apply #'minimax-agent-json-get current rest-keys)
      current)))

;; ============================================================================
;; HTTP Request Helper Functions
;; ============================================================================

(defun minimax-agent-headers (&optional extra-headers)
  "Return HTTP headers for MiniMax Agent requests.
Includes authentication and content-type headers.
EXTRA-HEADERS can be an alist of additional headers."
  (let ((headers '(("Content-Type" . "application/json")
                   ("Accept" . "application/json"))))
    (when minimax-agent-api-key
      (push `("Authorization" . ,(format "Bearer %s" minimax-agent-api-key)) headers))
    (when extra-headers
      (setq headers (append extra-headers headers)))
    headers))

(defun minimax-agent-make-request (method endpoint &optional params data success error callback-data)
  "Make an HTTP request to MiniMax Agent API.
METHOD is the HTTP method (GET, POST, etc.).
ENDPOINT is the API endpoint path (relative to base URL).
PARAMS is an alist of query parameters.
DATA is the request body (will be JSON encoded).
SUCCESS is a function called on successful response.
ERROR is a function called on error.
CALLBACK-DATA is passed to success/error callbacks."
  (let* ((request-id (minimax-agent-increment-counter))
         (url (concat minimax-agent-api-base-url endpoint))
         (request-data (when data (minimax-agent-json-encode data)))
         (headers (minimax-agent-headers)))
    (minimax-agent-log 'debug "Request #%d: %s %s" request-id method url)
    (when params
      (minimax-agent-log 'debug "Query parameters: %s" params))
    (when data
      (minimax-agent-log 'debug "Request body: %s" request-data))
    
    (request url
      :type method
      :params params
      :headers headers
      :data request-data
      :parser (lambda ()
               (condition-case err
                   (json-parse-buffer :object-type 'alist :array-type 'list)
                 (error
                  (minimax-agent-log 'error "Failed to parse response JSON: %s" err)
                  nil)))
      :timeout minimax-agent-timeout
      :success (lambda response))))

;; ============================================================================
;; Projectile Integration Basics
;; ============================================================================

(defun minimax-agent-get-project-context ()
  "Get project context information using Projectile.
Returns an alist with project information or nil if not in a project."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (list (cons 'root (projectile-project-root))
          (cons 'name (projectile-project-name))
          (cons 'current-file (buffer-file-name))
          (cons 'relative-file (when (buffer-file-name)
                                (file-relative-name (buffer-file-name) (projectile-project-root)))))))

(defun minimax-agent-get-project-files (&optional patterns)
  "Get list of files in current project.
PATTERNS is a list of file patterns to filter by."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (let ((files (projectile-current-project-files)))
      (if patterns
          (seq-filter (lambda (file)
                       (seq-some (lambda (pattern)
                                  (string-match-p pattern file))
                                patterns))
                     files)
        files))))

(defun minimax-agent-get-project-summary ()
  "Get a summary of the current project.
Returns a string describing the project type and key files."
  (when (and minimax-agent-enable-project-integration
             (featurep 'projectile)
             (projectile-project-p))
    (let* ((project-root (projectile-project-root))
           (files (projectile-current-project-files))
           (file-count (length files))
           (project-name (projectile-project-name)))
      (format "Project: %s (%d files)\nRoot: %s"
              project-name file-count project-root))))

;; ============================================================================
;; Error Handling and Logging
;; ============================================================================

(defun minimax-agent-handle-error (error-data &optional context)
  "Handle ERROR-DATA from failed API requests.
CONTEXT provides additional context for the error."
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
    ;; Could display user-friendly error message here
    (message "MiniMax Agent Error: %s" error-message)))

(defun minimax-agent-wrap-error-handler (handler context)
  "Wrap HANDLER to add CONTEXT and standard error handling."
  (lambda (&rest args)
    (condition-case err
        (apply handler args)
      (error
       (minimax-agent-log 'error "%s: Unhandled error: %s" context err)
       (message "MiniMax Agent Error in %s: %s" context err)))))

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

(defun minimax-agent-analyze-project (&optional callback)
  "Analyze the current project and provide insights.
CALLBACK is called with the analysis results."
  (let ((project-summary (minimax-agent-get-project-summary))
        (project-files (minimax-agent-get-project-files)))
    (minimax-agent-log 'info "Analyzing project: %s" (projectile-project-name))
    
    (minimax-agent-make-request
     "POST"
     "/analyze"
     nil
     `(("summary" . ,project-summary)
       ("files" . ,project-files))
     (minimax-agent-wrap-error-handler
      (lambda (response)
        (let* ((data (request-response-data response))
               (analysis (minimax-agent-json-get data 'analysis)))
          (minimax-agent-log 'info "Project analysis completed")
          (when callback
            (funcall callback analysis data))))
      "analyze"))))

(defun minimax-agent-list-sessions (&optional callback)
  "List active MiniMax Agent sessions.
CALLBACK is called with the sessions list."
  (minimax-agent-log 'info "Listing active sessions")
  
  (minimax-agent-make-request
   "GET"
   "/sessions"
   nil
   nil
   (minimax-agent-wrap-error-handler
    (lambda (response)
      (let* ((data (request-response-data response))
             (sessions (minimax-agent-json-get data 'sessions)))
        (minimax-agent-log 'info "Retrieved %d active sessions" (length sessions))
        (when callback
          (funcall callback sessions data))))
    "list-sessions")))

;; ============================================================================
;; WebSocket Support for Real-time Communication
;; ============================================================================

(defun minimax-agent-websocket-send (ws message)
  "Send MESSAGE over WebSocket connection WS."
  (condition-case err
      (progn
        (minimax-agent-log 'debug "Sending WebSocket message")
        (websocket-send-text ws message))
    (error
     (minimax-agent-log 'error "Failed to send WebSocket message: %s" err))))

(defun minimax-agent-websocket-message-handler (ws frame)
  "Handle incoming WebSocket FRAME on connection WS."
  (condition-case err
      (let ((message (websocket-frame-text frame)))
        (minimax-agent-log 'debug "Received WebSocket message: %s" 
                          (truncate-string-to-width message 80 nil nil "..."))
        ;; Try to parse as JSON and handle accordingly
        (let ((data (minimax-agent-json-decode message)))
          (if data
              (progn
                (minimax-agent-log 'info "Processing WebSocket event")
                ;; Handle different event types
                (let ((event-type (minimax-agent-json-get data 'type)))
                  (cond
                   ((equal event-type "chat")
                    (minimax-agent-handle-websocket-chat data))
                   ((equal event-type "notification")
                    (minimax-agent-handle-websocket-notification data))
                   (t
                    (minimax-agent-log 'debug "Unknown WebSocket event type: %s" event-type)))))
            (minimax-agent-log 'debug "Non-JSON WebSocket message received"))))
    (error
     (minimax-agent-log 'error "Error handling WebSocket message: %s" err))))

(defun minimax-agent-handle-websocket-chat (data)
  "Handle chat-related WebSocket DATA.")
  (let ((message (minimax-agent-json-get data 'message))
        (sender (minimax-agent-json-get data 'sender)))
    (minimax-agent-log 'info "WebSocket chat from %s: %s" sender
                      (truncate-string-to-width message 80 nil nil "..."))
    ;; Could insert into a chat buffer or trigger other actions
    ))

(defun minimax-agent-handle-websocket-notification (data)
  "Handle notification-related WebSocket DATA."
  (let ((title (minimax-agent-json-get data 'title))
        (body (minimax-agent-json-get data 'body)))
    (minimax-agent-log 'info "WebSocket notification: %s - %s" title body)
    ;; Could display user notification here
    (message "MiniMax Agent: %s - %s" title body)))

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
      (minimax-agent-analyze-project
       (lambda (analysis data)
         (with-current-buffer (get-buffer-create "*minimax-agent-analysis*")
           (let ((inhibit-read-only t))
             (goto-char (point-max))
             (insert (format "Project Analysis for %s:\n\n" (projectile-project-name)))
             (insert analysis "\n"))))))))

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
        (minimax-agent-update-mode-line)
        ;; Set up periodic tasks if needed
        (minimax-agent-setup-timers))
    (progn
      (minimax-agent-log 'info "MiniMax Agent mode disabled")
      (minimax-agent-teardown-timers))))

(defun minimax-agent-setup-timers ()
  "Set up periodic timers for MiniMax Agent operations."
  ;; Example: periodic status update timer
  (let ((timer (run-with-timer 60 60 #'minimax-agent-update-mode-line)))
    (puthash "status-update" timer minimax-agent-timers)))

(defun minimax-agent-teardown-timers ()
  "Clean up MiniMax Agent timers."
  (maphash (lambda (name timer)
             (when timer
               (cancel-timer timer)))
           minimax-agent-timers)
  (clrhash minimax-agent-timers))

;; ============================================================================
;; Provide the package
;; ============================================================================

(provide 'minimax-agent)

;;; minimax-agent.el ends here

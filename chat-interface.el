;;; chat-interface.el --- Real-time chat interface for Emacs

;; Copyright (C) 2025

;; Author: Chat Interface Developer
;; Keywords: chat, communication, websocket, http, json

;; This file is free software; you can redistribute it and/or modify
;; it under the terms of the GNU General Public License as published by
;; the Free Software Foundation; either version 3, or (at your option)
;; any later version.

;; This file is distributed in the hope that it will be useful,
;; but WITHOUT ANY WARRANTY; without even the implied warranty of
;; MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE.  See the
;; GNU General Public License for more details.

;; You should have received a copy of the GNU General Public License
;; along with this program.  If not, see <http://www.gnu.org/licenses/>.

;;; Commentary:

;; This package provides a real-time chat interface for Emacs with the following features:
;;
;; 1. Chat buffer creation and management
;;    - get-buffer-create for stable buffer identities
;;    - Dedicated major mode with appropriate keybindings
;;    - Buffer lifecycle management (creation, cleanup, renaming)
;;    - Activity tracking in mode-line
;;
;; 2. HTTP requests for sending/receiving messages
;;    - REST API integration using Request.el or url.el
;;    - JSON serialization and parsing
;;    - Error handling and backoff strategies
;;    - Authentication via auth-sources
;;
;; 3. WebSocket integration for real-time updates
;;    - emacs-websocket library integration
;;    - Bi-directional real-time communication
;;    - Automatic reconnection with exponential backoff
;;    - Message callbacks and event handling
;;
;; 4. Message formatting and display
;;    - Consistent message insertion at buffer end
;;    - Faces for authors, timestamps, and highlights
;;    - Auto-scrolling and cursor management
;;    - Mentions and notification highlighting
;;
;; 5. Conversation history management
;;    - Cursor-based pagination for message history
;;    - Message ID tracking for synchronization
;;    - Context window management (truncation/summarization)
;;    - Local persistence and caching

;;; Code:

(require 'json)
(require 'url)
(require 'websocket)
(require 'cl-lib)
(require 'auth-source)
(require 'timer)
(require 'run-with-idle-timer)

;; Configuration
(defgroup chat-interface nil
  "Real-time chat interface configuration."
  :prefix "chat-"
  :group 'communication)

(defcustom chat-api-base-url "https://api.example.com"
  "Base URL for chat API endpoints."
  :type 'string
  :group 'chat-interface)

(defcustom chat-websocket-url "wss://api.example.com/ws"
  "WebSocket URL for real-time communication."
  :type 'string
  :group 'chat-interface)

(defcustom chat-max-history 1000
  "Maximum number of messages to keep in history."
  :type 'integer
  :group 'chat-interface)

(defcustom chat-idle-update-interval 0.5
  "Interval in seconds for idle timers updating the interface."
  :type 'number
  :group 'chat-interface)

(defcustom chat-heartbeat-interval 30
  "Interval in seconds for WebSocket heartbeat pings."
  :type 'number
  :group 'chat-interface)

(defcustom chat-reconnect-attempts 5
  "Maximum number of reconnection attempts."
  :type 'integer
  :group 'chat-interface)

(defcustom chat-reconnect-delay 2
  "Initial delay in seconds for reconnection backoff."
  :type 'number
  :group 'chat-interface)

(defvar chat-buffers (make-hash-table :test 'equal)
  "Hash table storing chat buffers by conversation ID.")

(defvar chat-connections (make-hash-table :test 'equal)
  "Hash table storing WebSocket connections by conversation ID.")

(defvar chat-message-cursors (make-hash-table :test 'equal)
  "Hash table storing message cursors for pagination.")

(defvar chat-websocket-remainder ""
  "Remainder buffer for WebSocket message parsing.")

;; Faces for message display
(defface chat-author-face
  '((t :inherit font-lock-function-name-face :weight bold))
  "Face for chat message authors."
  :group 'chat-interface)

(defface chat-timestamp-face
  '((t :inherit font-lock-comment-face :italic t))
  "Face for chat message timestamps."
  :group 'chat-interface)

(defface chat-message-face
  '((t :inherit default))
  "Face for chat message content."
  :group 'chat-interface)

(defface chat-mention-face
  '((t :inherit font-lock-warning-face :weight bold))
  "Face for mentions and highlights."
  :group 'chat-interface)

(defface chat-system-face
  '((t :inherit font-lock-comment-face :italic t))
  "Face for system messages."
  :group 'chat-interface)

;;; Chat buffer management

(defun chat-get-buffer (conversation-id &optional create)
  "Get or create a chat buffer for CONVERSATION-ID.
If CREATE is non-nil, create the buffer if it doesn't exist."
  (let* ((buffer-name (format "*chat:%s*" conversation-id))
         (buffer (get-buffer buffer-name)))
    (if (or buffer create)
        (progn
          (when create
            (unless buffer
              (setq buffer (get-buffer-create buffer-name))
              (with-current-buffer buffer
                (chat-mode)
                (setq chat-conversation-id conversation-id)))
            (puthash conversation-id buffer chat-buffers))
          buffer)
      (get-buffer buffer-name))))

(defun chat-mode-setup ()
  "Initialize chat mode for the current buffer."
  (setq buffer-read-only t)
  (setq-local scroll-conservatively 101)
  (setq-local scroll-margin 5)
  (setq-local show-trailing-whitespace nil))

(define-derived-mode chat-mode special-mode "Chat"
  "Major mode for chat interface."
  (chat-mode-setup))

(defun chat-cleanup-buffer (conversation-id)
  "Clean up chat buffer for CONVERSATION-ID."
  (let ((buffer (gethash conversation-id chat-buffers)))
    (when buffer
      (kill-buffer buffer)
      (remhash conversation-id chat-buffers))))

;;; Message formatting and display

(defun chat-format-message (author timestamp message &optional is-system)
  "Format a chat message with AUTHOR, TIMESTAMP, and MESSAGE.
If IS-SYSTEM is non-nil, use system message formatting."
  (let ((author-face (if is-system 'chat-system-face 'chat-author-face))
        (message-face (if is-system 'chat-system-face 'chat-message-face)))
    (format "%s %s: %s"
            (propertize (format-time-string "%H:%M:%S" timestamp)
                        'face 'chat-timestamp-face)
            (propertize author 'face author-face)
            (propertize message 'face message-face))))

(defun chat-insert-message (conversation-id author message &optional timestamp is-system)
  "Insert a message into the chat buffer for CONVERSATION-ID."
  (let ((buffer (chat-get-buffer conversation-id)))
    (when buffer
      (with-current-buffer buffer
        (let ((inhibit-read-only t))
          (goto-char (point-max))
          (insert (chat-format-message 
                   author (or timestamp (current-time)) message is-system))
          (insert "\n")
          (chat-auto-scroll))))))

(defun chat-auto-scroll ()
  "Automatically scroll to show the latest message if near the end."
  (when (and (>= (point) (- (point-max) 20))
             (not (and (boundp 'temporary-goal-column) temporary-goal-column)))
    (goto-char (point-max))
    (recenter -1)))

(defun chat-highlight-mentions (message)
  "Highlight mentions in MESSAGE text."
  (replace-regexp-in-string "@\\(\\sw+\\)" 
                            (lambda (match)
                              (propertize match 'face 'chat-mention-face))
                            message))

;;; HTTP client for REST API operations

(cl-defun chat-http-request (url &key (type "GET") data headers success error timeout)
  "Make an HTTP request to URL with TYPE and DATA.
SUCCESS and ERROR are callback functions.
Returns a process object."
  (let ((json-data (when data (json-encode data)))
        (default-headers '(("Content-Type" . "application/json"))))
    (url-retrieve url
                  (lambda (status)
                    (let ((response (buffer-string)))
                      (if (eq (car status) :success)
                          (let ((parsed (ignore-errors (json-parse-string response))))
                            (when success (funcall success parsed)))
                        (when error (funcall error status)))))
                  (append (list type)
                          (when json-data (list payload))
                          (cons (append default-headers headers)))
                  timeout)))

(defun chat-get-conversation (conversation-id)
  "Get conversation metadata for CONVERSATION-ID."
  (chat-http-request (format "%s/conversations/%s" chat-api-base-url conversation-id)
                     :success (lambda (data)
                               (message "Retrieved conversation: %s" data))))

(defun chat-send-message (conversation-id message-text)
  "Send MESSAGE-TEXT to CONVERSATION-ID via HTTP."
  (chat-http-request 
   (format "%s/conversations/%s/messages" chat-api-base-url conversation-id)
   :type "POST"
   :data `((text . ,message-text))
   :success (lambda (data)
             (message "Message sent successfully"))
   :error (lambda (error)
           (message "Failed to send message: %S" error))))

(defun chat-load-history (conversation-id &optional cursor limit)
  "Load message history for CONVERSATION-ID.
CURSOR is the pagination cursor. LIMIT is max messages to fetch."
  (chat-http-request 
   (format "%s/conversations/%s/messages" chat-api-base-url conversation-id)
   :headers `(("Cursor" . ,(or cursor ""))
              ("Limit" . ,(number-to-string (or limit 50))))
   :success (lambda (data)
             (let ((messages (alist-get 'messages data))
                   (next-cursor (alist-get 'next_cursor data)))
               (dolist (msg messages)
                 (chat-insert-message conversation-id
                                    (alist-get 'author msg)
                                    (alist-get 'text msg)
                                    (ignore-errors (date-to-time (alist-get 'timestamp msg)))))
               (when next-cursor
                 (puthash conversation-id next-cursor chat-message-cursors))))))

;;; WebSocket client for real-time communication

(defun chat-websocket-connect (conversation-id)
  "Connect to WebSocket for CONVERSATION-ID."
  (let ((ws (websocket-open 
             (format "%s/%s" chat-websocket-url conversation-id)
             :on-message (apply-partially 'chat-websocket-handle-message conversation-id)
             :on-close (apply-partially 'chat-websocket-handle-close conversation-id))))
    (puthash conversation-id ws chat-connections)
    (chat-websocket-start-heartbeat conversation-id)
    ws))

(defun chat-websocket-disconnect (conversation-id)
  "Disconnect WebSocket for CONVERSATION-ID."
  (let ((ws (gethash conversation-id chat-connections)))
    (when ws
      (chat-websocket-stop-heartbeat conversation-id)
      (websocket-close ws)
      (remhash conversation-id chat-connections))))

(defun chat-websocket-handle-message (conversation-id ws frame)
  "Handle incoming WebSocket message FRAME for CONVERSATION-ID."
  (let* ((text (websocket-frame-text frame))
         (msg (ignore-errors (json-parse-string text))))
    (when msg
      (let ((type (alist-get 'type msg))
            (data (alist-get 'data msg)))
        (pcase type
          ("message" (chat-websocket-process-message conversation-id data))
          ("presence" (chat-websocket-process-presence conversation-id data))
          ("typing" (chat-websocket-process-typing conversation-id data))
          ("system" (chat-websocket-process-system conversation-id data))
          (_ (message "Unknown message type: %s" type)))))))

(defun chat-websocket-handle-close (conversation-id ws)
  "Handle WebSocket close event for CONVERSATION-ID."
  (message "WebSocket connection closed for conversation %s" conversation-id)
  (remhash conversation-id chat-connections)
  (chat-websocket-reconnect conversation-id))

(defun chat-websocket-process-message (conversation-id data)
  "Process incoming message DATA for CONVERSATION-ID."
  (chat-insert-message conversation-id
                     (alist-get 'author data)
                     (alist-get 'text data)
                     (ignore-errors (date-to-time (alist-get 'timestamp data)))))

(defun chat-websocket-process-presence (conversation-id data)
  "Process presence update DATA for CONVERSATION-ID."
  (let ((user (alist-get 'user data))
        (status (alist-get 'status data)))
    (message "%s is now %s" user status)))

(defun chat-websocket-process-typing (conversation-id data)
  "Process typing indicator DATA for CONVERSATION-ID."
  (let ((user (alist-get 'user data))
        (typing (alist-get 'typing data)))
    (message "%s is %s typing" user (if typing "" "not"))))

(defun chat-websocket-process-system (conversation-id data)
  "Process system message DATA for CONVERSATION-ID."
  (chat-insert-message conversation-id
                     "System"
                     (alist-get 'message data)
                     nil t))

(defun chat-websocket-send (conversation-id data)
  "Send DATA via WebSocket for CONVERSATION-ID."
  (let ((ws (gethash conversation-id chat-connections)))
    (when ws
      (websocket-send-text ws (json-encode data)))))

(defun chat-websocket-send-message (conversation-id message-text)
  "Send MESSAGE-TEXT via WebSocket for CONVERSATION-ID."
  (chat-websocket-send conversation-id
                      `((type . "message")
                        (data . ((text . ,message-text))))))

;; WebSocket heartbeat and reconnection

(defvar chat-heartbeat-timers (make-hash-table :test 'equal)
  "Hash table storing heartbeat timers by conversation ID.")

(defvar chat-reconnect-attempts (make-hash-table :test 'equal)
  "Hash table storing reconnect attempt counts by conversation ID.")

(defun chat-websocket-start-heartbeat (conversation-id)
  "Start heartbeat timer for CONVERSATION-ID."
  (let ((timer (run-with-timer chat-heartbeat-interval 
                              chat-heartbeat-interval
                              (lambda ()
                                (chat-websocket-send conversation-id 
                                                   '((type . "ping")))))))
    (puthash conversation-id timer chat-heartbeat-timers)))

(defun chat-websocket-stop-heartbeat (conversation-id)
  "Stop heartbeat timer for CONVERSATION-ID."
  (let ((timer (gethash conversation-id chat-heartbeat-timers)))
    (when timer
      (cancel-timer timer)
      (remhash conversation-id chat-heartbeat-timers))))

(defun chat-websocket-reconnect (conversation-id)
  "Attempt to reconnect WebSocket for CONVERSATION-ID with exponential backoff."
  (let ((attempts (gethash conversation-id chat-reconnect-attempts 0)))
    (when (< attempts chat-reconnect-attempts)
      (puthash conversation-id (1+ attempts) chat-reconnect-attempts)
      (let ((delay (* chat-reconnect-delay (expt 2 attempts))))
        (run-with-timer delay nil
                        (lambda ()
                          (message "Reconnecting to chat %s (attempt %d)" 
                                 conversation-id (1+ attempts))
                          (chat-websocket-connect conversation-id)))))))

;;; Conversation management

(defun chat-start-conversation (conversation-id)
  "Start a chat conversation with CONVERSATION-ID."
  (chat-get-buffer conversation-id t)
  (chat-load-history conversation-id)
  (chat-websocket-connect conversation-id))

(defun chat-end-conversation (conversation-id)
  "End chat conversation with CONVERSATION-ID."
  (chat-websocket-disconnect conversation-id)
  (chat-cleanup-buffer conversation-id))

(defun chat-join-conversation (conversation-id)
  "Join existing chat CONVERSATION-ID."
  (chat-start-conversation conversation-id))

(defun chat-leave-conversation (conversation-id)
  "Leave chat CONVERSATION-ID."
  (chat-end-conversation conversation-id))

;;; Message input and sending

(defun chat-send-input (conversation-id)
  "Send message input from the minibuffer for CONVERSATION-ID."
  (interactive "sConversation ID: ")
  (let ((text (read-from-minibuffer "Message: ")))
    (when (and text (> (length text) 0))
      ;; Send via WebSocket if connected, otherwise via HTTP
      (if (gethash conversation-id chat-connections)
          (chat-websocket-send-message conversation-id text)
        (chat-send-message conversation-id text))
      ;; Insert locally immediately for better UX
      (chat-insert-message conversation-id "You" text))))

(defun chat-send-at-point (conversation-id)
  "Send message at point to CONVERSATION-ID."
  (interactive "sConversation ID: ")
  (let ((text (buffer-substring-no-properties (line-beginning-position) 
                                            (line-end-position))))
    (when (and text (> (length text) 0))
      (chat-websocket-send-message conversation-id text)
      (chat-insert-message conversation-id "You" text))))

;;; History and pagination

(defun chat-load-more-history (conversation-id)
  "Load more message history for CONVERSATION-ID."
  (interactive "sConversation ID: ")
  (let ((cursor (gethash conversation-id chat-message-cursors)))
    (when cursor
      (chat-load-history conversation-id cursor))))

(defun chat-scroll-to-end (conversation-id)
  "Scroll chat buffer for CONVERSATION-ID to end."
  (let ((buffer (chat-get-buffer conversation-id)))
    (when buffer
      (with-current-buffer buffer
        (goto-char (point-max))
        (recenter -1)))))

;;; Context management

(defun chat-truncate-history (conversation-id)
  "Truncate chat history for CONVERSATION-ID if it exceeds limits."
  (let ((buffer (chat-get-buffer conversation-id)))
    (when buffer
      (with-current-buffer buffer
        (when (> (count-lines (point-min) (point-max)) chat-max-history)
          (let ((inhibit-read-only t))
            (goto-char (point-min))
            (forward-line 50)
            (delete-region (point-min) (point)))
            (chat-scroll-to-end conversation-id)))))))

(defun chat-summarize-context (conversation-id)
  "Generate a summary of the current conversation context."
  (let ((buffer (chat-get-buffer conversation-id)))
    (when buffer
      (with-current-buffer buffer
        (buffer-substring (point-min) (point-max))))))

;;; Timer-based updates

(defun chat-start-updates ()
  "Start periodic updates for all chat buffers."
  (run-with-idle-timer chat-idle-update-interval t 'chat-update-all-buffers))

(defun chat-stop-updates ()
  "Stop periodic updates for all chat buffers."
  (cancel-function-timers 'chat-update-all-buffers))

(defun chat-update-all-buffers ()
  "Update all chat buffers (for periodic maintenance tasks)."
  (maphash (lambda (conversation-id buffer)
             (when (buffer-live-p buffer)
               (chat-truncate-history conversation-id)))
           chat-buffers))

;;; Utility functions

(defun chat-list-conversations ()
  "List all active conversations."
  (hash-table-keys chat-buffers))

(defun chat-get-conversation-info (conversation-id)
  "Get status information for CONVERSATION-ID."
  (let* ((buffer (gethash conversation-id chat-buffers))
         (ws (gethash conversation-id chat-connections))
         (cursor (gethash conversation-id chat-message-cursors))
         (buffer-exists (and buffer (buffer-live-p buffer)))
         (ws-connected (and ws (websocket-openp ws))))
    `((conversation-id . ,conversation-id)
      (buffer-exists . ,buffer-exists)
      (ws-connected . ,ws-connected)
      (has-more-history . ,(not (null cursor))))))

(defun chat-status ()
  "Show status of all chat connections."
  (interactive)
  (let ((status-buffer (get-buffer-create "*chat-status*")))
    (with-current-buffer status-buffer
      (let ((inhibit-read-only t))
        (erase-buffer)
        (insert "Chat Interface Status\n")
        (insert "=====================\n\n")
        (dolist (conversation-id (chat-list-conversations))
          (let ((info (chat-get-conversation-info conversation-id)))
            (insert (format "Conversation: %s\n" conversation-id))
            (insert (format "  Buffer: %s\n" 
                          (if (alist-get 'buffer-exists info) "Active" "None")))
            (insert (format "  WebSocket: %s\n" 
                          (if (alist-get 'ws-connected info) "Connected" "Disconnected")))
            (insert (format "  History: %s\n" 
                          (if (alist-get 'has-more-history info) "Available" "At start")))
            (insert "\n")))))
    (switch-to-buffer status-buffer)))

;;; Authentication

(defun chat-get-auth-token ()
  "Get authentication token from auth-sources."
  (auth-source-search :host (string-remove-prefix "https://" 
                                                  (string-remove-prefix "http://"
                                                                        chat-api-base-url))
                     :user "chat"
                     :require '(:secret)
                     :create t))

(defun chat-set-auth-token (token)
  "Set authentication TOKEN in auth-sources."
  (auth-source-store "chat"
                    :host (string-remove-prefix "https://" 
                                              (string-remove-prefix "http://"
                                                                    chat-api-base-url))
                    :user "chat"
                    :secret token))

;;; Main interface commands

;;;###autoload
(defun chat-start (conversation-id)
  "Start chatting in CONVERSATION-ID."
  (interactive "sConversation ID: ")
  (chat-start-conversation conversation-id)
  (switch-to-buffer (chat-get-buffer conversation-id))
  (message "Started chat in conversation: %s" conversation-id))

;;;###autoload
(defun chat-quit (conversation-id)
  "Quit chatting in CONVERSATION-ID."
  (interactive "sConversation ID: ")
  (chat-end-conversation conversation-id)
  (message "Ended chat in conversation: %s" conversation-id))

;; Keybindings for chat mode
(define-key chat-mode-map (kbd "RET") 'chat-send-current-message)
(define-key chat-mode-map (kbd "C-c C-c") 'chat-send-current-message)
(define-key chat-mode-map (kbd "C-c C-n") 'chat-scroll-to-end)
(define-key chat-mode-map (kbd "C-c C-p") 'chat-load-more-history)
(define-key chat-mode-map (kbd "C-c C-s") 'chat-status)

(defun chat-send-current-message (conversation-id)
  "Send the current message in the chat buffer."
  (interactive (list (or (and (boundp 'chat-conversation-id) chat-conversation-id)
                         (read-from-minibuffer "Conversation ID: "))))
  (let ((text (buffer-substring-no-properties (line-beginning-position) 
                                            (line-end-position))))
    (when (and text (> (length text) 0))
      (if (gethash conversation-id chat-connections)
          (chat-websocket-send-message conversation-id text)
        (chat-send-message conversation-id text))
      (chat-insert-message conversation-id "You" text)
      (delete-region (line-beginning-position) (line-end-position))
      (forward-line 1))))

;; Initialize the chat interface
(provide 'chat-interface)

;;; chat-interface.el ends here

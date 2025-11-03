;;; commands.el --- Comprehensive MiniMax Agent integration for Emacs

;; Author: MiniMax Agent Integration Team
;; Version: 1.0.0
;; Keywords: tools, convenience
;; URL: https://kvajjoknjjpteqhydtcz.supabase.co

;; This file is part of Emacs MiniMax integration.

;;; Commentary:

;; This package provides comprehensive commands and keybindings for seamless
;; integration of MiniMax Agent with Emacs. It includes:
;;
;; 1. Interactive commands (M-x) for all major functions
;; 2. Keybinding configurations for common operations
;; 3. Menu integration and status display
;; 4. Completion and project selection interfaces
;; 5. Integration with existing Emacs workflows

;;; Code:

(require 'request)
(require 'json)
(require 'projectile)
(require 'ido)
(require 'tabulated-list)
(require 'widget)

;;; Customization

(defgroup emacs-minimax-commands nil
  "Commands for MiniMax Agent integration."
  :group 'minimax)

(defcustom emacs-minimax-commands-api-url "https://kvajjoknjjpteqhydtcz.supabase.co/functions/v1"
  "Base URL for MiniMax API."
  :type 'string
  :group 'emacs-minimax-commands)

(defcustom emacs-minimax-commands-api-key "eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6Imt2YWpqb2tuampwdGVxaHlkdGN6Iiwicm9sZSI6ImFub24iLCJpYXQiOjE3NjE5MzQ4MzYsImV4cCI6MjA3NzUxMDgzNn0.rwYnk4Tne06PtGPmB_i-jFX7X5Y6clc1OZcvUF9D_EA"
  "API key for MiniMax backend."
  :type 'string
  :group 'emacs-minimax-commands)

(defcustom emacs-minimax-commands-keymap-prefix (kbd "C-c m")
  "Prefix key for MiniMax commands."
  :type 'key-sequence
  :group 'emacs-minimax-commands)

(defvar emacs-minimax-commands-project-id nil
  "Current project ID.")

(defvar emacs-minimax-commands-conversation-id nil
  "Current conversation ID.")

(defvar emacs-minimax-commands-projects-cache nil
  "Cache for project list.")

(defvar emacs-minimax-commands-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map emacs-minimax-commands-keymap-prefix 'emacs-minimax-commands-prefix-map)
    map)
  "Keymap for emacs-minimax-commands mode.")

(defvar emacs-minimax-commands-prefix-map
  (let ((map (make-sparse-keymap)))
    (define-key map "u" 'emacs-minimax-commands-upload-project)
    (define-key map "l" 'emacs-minimax-commands-list-projects)
    (define-key map "c" 'emacs-minimax-commands-chat)
    (define-key map "p" 'emacs-minimax-commands-select-project)
    (define-key map "h" 'emacs-minimax-commands-get-history)
    (define-key map "s" 'emacs-minimax-commands-show-status)
    (define-key map "f" 'emacs-minimax-commands-open-file)
    (define-key map "v" 'emacs-minimax-commands-view-file-versions)
    (define-key map "d" 'emacs-minimax-commands-compare-versions)
    (define-key map "r" 'emacs-minimax-commands-refresh-projects)
    (define-key map "?" 'emacs-minimax-commands-help)
    map)
  "Prefix keymap for MiniMax commands.")

;;; Core Functions

(defun emacs-minimax-commands--api-headers ()
  "Return API headers for requests."
  `(("Content-Type" . "application/json")
    ("apikey" . ,emacs-minimax-commands-api-key)))

(defun emacs-minimax-commands--make-request (endpoint &rest args)
  "Make API request to ENDPOINT with ARGS."
  (apply 'request (concat emacs-minimax-commands-api-url "/" endpoint) args))

(defun emacs-minimax-commands--handle-response (success-callback error-callback)
  "Return a handler for request responses with SUCCESS-CALLBACK and ERROR-CALLBACK."
  (cl-function
   (lambda (&key data &allow-other-keys)
     (if data
         (funcall success-callback data)
       (message "Empty response from server"))))
  (cl-function
   (lambda (&key error-thrown &allow-other-keys)
     (message "API request failed: %S" error-thrown)
     (when error-callback
       (funcall error-callback error-thrown)))))

;;; Project Management

(defun emacs-minimax-commands-upload-project ()
  "Upload current Projectile project to MiniMax backend."
  (interactive)
  (let* ((project-root (projectile-project-root))
         (project-name (projectile-project-name)))
    (unless project-root
      (error "Not in a Projectile project"))
    
    (let ((files (projectile-current-project-files))
          (inhibit-message t))
      (message "Uploading %d files from %s..." (length files) project-name)
      
      (let ((file-data (mapcar
                        (lambda (file)
                          (let* ((full-path (expand-file-name file project-root))
                                 (content (with-temp-buffer
                                           (insert-file-contents full-path)
                                           (buffer-string)))
                                 (file-type (file-name-extension file)))
                            `((path . ,file)
                              (content . ,content)
                              (file_type . ,file-type)
                              (size . ,(length content)))))
                        files)))
        (emacs-minimax-commands--make-request
         "upload-project"
         :type "POST"
         :headers (emacs-minimax-commands--api-headers)
         :data (json-encode `((projectName . ,project-name)
                              (rootPath . ,project-root)
                              (files . ,file-data)))
         :parser 'json-read
         :success (cl-function
                   (lambda (&key data &allow-other-keys)
                     (let ((project-id (alist-get 'id (alist-get 'project (alist-get 'data data))))
                           (conversation-id (alist-get 'id (alist-get 'conversation (alist-get 'data data)))))
                       (setq emacs-minimax-commands-project-id project-id)
                       (setq emacs-minimax-commands-conversation-id conversation-id)
                       (message "✅ Project uploaded successfully! Ready to chat.")
                       (emacs-minimax-commands-refresh-projects))))
         :error (cl-function
                 (lambda (&key error-thrown &allow-other-keys)
                   (message "❌ Upload failed: %S" error-thrown))))))))

(defun emacs-minimax-commands-list-projects ()
  "Display list of all projects in a buffer."
  (interactive)
  (emacs-minimax-commands--make-request
   "list-projects"
   :type "POST"
   :headers (emacs-minimax-commands--api-headers)
   :data (json-encode '())
   :parser 'json-read
   :success (cl-function
             (lambda (&key data &allow-other-keys)
               (let ((projects (alist-get 'projects (alist-get 'data data))))
                 (setq emacs-minimax-commands-projects-cache projects)
                 (emacs-minimax-commands--show-projects-buffer projects))))))

(defun emacs-minimax-commands-select-project (&optional project-id)
  "Select a project from completion list."
  (interactive)
  (let ((projects (or emacs-minimax-commands-projects-cache
                     (progn
                       (message "Loading projects...")
                       (emacs-minimax-commands--load-projects-sync)))))
    (if (null projects)
        (message "No projects available. Upload a project first.")
      (let* ((project-names (mapcar (lambda (p) (cons (alist-get 'name p) p)) projects))
             (selected (completing-read "Select project: " project-names nil t)))
        (let ((project (cdr (assoc selected project-names))))
          (when project
            (setq emacs-minimax-commands-project-id (alist-get 'id project))
            (message "Selected project: %s" (alist-get 'name project))))))))

(defun emacs-minimax-commands--load-projects-sync ()
  "Load projects synchronously."
  (let ((response nil))
    (request (concat emacs-minimax-commands-api-url "/list-projects")
      :type "POST"
      :headers (emacs-minimax-commands--api-headers)
      :data (json-encode '())
      :parser 'json-read
      :sync t
      :success (cl-function
                (lambda (&key data &allow-other-keys)
                  (setq response (alist-get 'projects (alist-get 'data data))))))
    response))

(defun emacs-minimax-commands-refresh-projects ()
  "Refresh the projects cache."
  (interactive)
  (setq emacs-minimax-commands-projects-cache nil)
  (emacs-minimax-commands-list-projects))

;;; Chat Interface

(defun emacs-minimax-commands-chat ()
  "Open chat interface with MiniMax Agent."
  (interactive)
  (unless emacs-minimax-commands-conversation-id
    (error "No active conversation. Upload a project first with C-c m u"))
  
  (let ((buffer (get-buffer-create "*MiniMax Chat*")))
    (pop-to-buffer buffer)
    (emacs-minimax-commands-chat-mode)
    (emacs-minimax-commands-get-history)
    (goto-char (point-max))
    (insert "\n\n> ")
    (emacs-minimax-commands--add-chat-keybindings)))

(defun emacs-minimax-commands-chat-mode ()
  "Major mode for MiniMax chat interface."
  (interactive)
  (kill-all-local-variables)
  (use-local-map emacs-minimax-commands-chat-mode-map)
  (setq major-mode 'emacs-minimax-commands-chat-mode)
  (setq mode-name "MiniMax Chat")
  (turn-on-visual-line-mode)
  (setq-local truncate-lines t)
  (run-hooks 'emacs-minimax-commands-chat-mode-hook))

(defvar emacs-minimax-commands-chat-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") 'emacs-minimax-commands-send-current-message)
    (define-key map (kbd "C-c C-c") 'emacs-minimax-commands-send-current-message)
    (define-key map (kbd "C-c C-r") 'emacs-minimax-commands-get-history)
    (define-key map (kbd "C-c C-u") 'emacs-minimax-commands-upload-project)
    (define-key map (kbd "C-c C-p") 'emacs-minimax-commands-select-project)
    map)
  "Keymap for chat mode.")

(defun emacs-minimax-commands--add-chat-keybindings ()
  "Add keybindings to chat buffer."
  (local-set-key (kbd "RET") 'emacs-minimax-commands-send-current-message)
  (local-set-key (kbd "C-c C-c") 'emacs-minimax-commands-send-current-message)
  (local-set-key (kbd "C-c C-r") 'emacs-minimax-commands-get-history))

(defun emacs-minimax-commands-send-message (message)
  "Send MESSAGE to MiniMax Agent."
  (interactive "sMessage: ")
  (unless emacs-minimax-commands-conversation-id
    (error "No active conversation"))
  
  (emacs-minimax-commands--make-request
   "send-message"
   :type "POST"
   :headers (emacs-minimax-commands--api-headers)
   :data (json-encode `((conversationId . ,emacs-minimax-commands-conversation-id)
                       (content . ,message)
                       (role . "user")))
   :parser 'json-read
   :success (cl-function
             (lambda (&key data &allow-other-keys)
               (message "Message sent ✓")))
   :error (cl-function
           (lambda (&key error-thrown &allow-other-keys)
             (message "Failed to send message: %S" error-thrown)))))

(defun emacs-minimax-commands-send-current-message ()
  "Send the current message in chat buffer."
  (interactive)
  (let* ((start (save-excursion
                  (beginning-of-line)
                  (forward-char 2)
                  (point)))
         (message (buffer-substring-no-properties start (line-end-position))))
    (when (string-match-p "\\S-" message)
      (emacs-minimax-commands-send-message message)
      (let ((inhibit-read-only t))
        (goto-char (point-max))
        (insert "\n\n> "))
      (emacs-minimax-commands-get-history))))

(defun emacs-minimax-commands-get-history ()
  "Get and display conversation history."
  (interactive)
  (unless emacs-minimax-commands-conversation-id
    (error "No active conversation"))
  
  (emacs-minimax-commands--make-request
   "get-conversation-history"
   :type "POST"
   :headers (emacs-minimax-commands--api-headers)
   :data (json-encode `((conversationId . ,emacs-minimax-commands-conversation-id)
                       (limit . 50)))
   :parser 'json-read
   :success (cl-function
             (lambda (&key data &allow-other-keys)
               (let ((messages (alist-get 'messages (alist-get 'data data))))
                 (emacs-minimax-commands--display-messages messages))))))

(defun emacs-minimax-commands--display-messages (messages)
  "Display MESSAGES in chat buffer."
  (with-current-buffer (get-buffer-create "*MiniMax Chat*")
    (let ((inhibit-read-only t))
      (goto-char (point-min))
      (forward-line 2)
      (delete-region (point) (point-max))
      (insert "MiniMax Agent Conversation\n")
      (insert "===========================\n\n")
      (dolist (msg messages)
        (let ((role (alist-get 'role msg))
              (content (alist-get 'content msg))
              (timestamp (alist-get 'timestamp msg)))
          (insert (format "[%s] %s:\n%s\n\n"
                        timestamp
                        (upcase (symbol-name role))
                        content)))))))

;;; File Management

(defun emacs-minimax-commands-open-file ()
  "Browse and open files from current project."
  (interactive)
  (unless emacs-minimax-commands-project-id
    (error "No project selected"))
  
  (emacs-minimax-commands--make-request
   "get-project"
   :type "POST"
   :headers (emacs-minimax-commands--api-headers)
   :data (json-encode `((projectId . ,emacs-minimax-commands-project-id)))
   :parser 'json-read
   :success (cl-function
             (lambda (&key data &allow-other-keys)
               (let ((files (alist-get 'files (alist-get 'data data))))
                 (emacs-minimax-commands--show-files-browser files))))))

(defun emacs-minimax-commands-view-file-versions (file-id)
  "View version history for FILE-ID."
  (interactive
   (list (emacs-minimax-commands--get-file-id-from-completion)))
  
  (emacs-minimax-commands--make-request
   "get-file-versions"
   :type "GET"
   :url (concat emacs-minimax-commands-api-url "/files/" file-id "/versions")
   :headers (emacs-minimax-commands--api-headers)
   :parser 'json-read
   :success (cl-function
             (lambda (&key data &allow-other-keys)
               (let ((versions (alist-get 'versions (alist-get 'data data))))
                 (emacs-minimax-commands--show-versions-buffer versions file-id))))))

(defun emacs-minimax-commands-compare-versions (file-id version1 version2)
  "Compare two versions of FILE-ID."
  (interactive
   (let* ((file-id (emacs-minimax-commands--get-file-id-from-completion))
          (versions (emacs-minimax-commands--get-file-versions-sync file-id)))
     (if (< (length versions) 2)
         (error "Need at least 2 versions to compare")
       (list file-id
             (completing-read "First version: " (mapcar (lambda (v) (cons (format "%s - %s" 
                                                                                   (alist-get 'version v)
                                                                                   (alist-get 'created_at v))
                                                                            v))
                                                        versions)
                              nil t)
             (completing-read "Second version: " (mapcar (lambda (v) (cons (format "%s - %s" 
                                                                                    (alist-get 'version v)
                                                                                    (alist-get 'created_at v))
                                                                             v))
                                                         versions)
                              nil t)))))
  
  (let ((version-num1 (if (consp version1) (alist-get 'version (cdr version1)) version1))
        (version-num2 (if (consp version2) (alist-get 'version (cdr version2)) version2)))
    (emacs-minimax-commands--make-request
     "compare-files"
     :type "POST"
     :headers (emacs-minimax-commands--api-headers)
     :data (json-encode `((fileId . ,file-id)
                         (version1 . ,(string-to-number version-num1))
                         (version2 . ,(string-to-number version-num2))))
     :parser 'json-read
     :success (cl-function
               (lambda (&key data &allow-other-keys)
                 (let ((diff (alist-get 'diff (alist-get 'data data))))
                   (emacs-minimax-commands--show-diff-buffer diff file-id)))))))

;;; Display Functions

(defun emacs-minimax-commands--show-projects-buffer (projects)
  "Display PROJECTS in a buffer."
  (pop-to-buffer "*MiniMax Projects*")
  (emacs-minimax-commands-projects-mode)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (tabulated-list-init-header)
    (tabulated-list-print)
    (dolist (project projects)
      (let* ((id (alist-get 'id project))
             (name (alist-get 'name project))
             (file-count (alist-get 'file_count project))
             (root-path (alist-get 'root_path project))
             (upload-date (alist-get 'upload_date project)))
        (tabulated-list-insert
         `[,(vector name)
           ,(vector (format "%d" file-count))
           ,(vector (or root-path "N/A"))
           ,(vector (or upload-date "N/A"))
           ,(vector id)])))))

(defun emacs-minimax-commands-projects-mode ()
  "Major mode for displaying projects."
  (interactive)
  (kill-all-local-variables)
  (use-local-map emacs-minimax-commands-projects-mode-map)
  (setq major-mode 'emacs-minimax-commands-projects-mode)
  (setq mode-name "MiniMax Projects")
  (tabulated-list-init-header)
  (tabulated-list-mode)
  (setq tabulated-list-format
        `[("Name" 30 t)
          ("Files" 8 t :right-align t)
          ("Path" 40 t)
          ("Uploaded" 20 t)
          ("ID" 36 t)])
  (run-hooks 'emacs-minimax-commands-projects-mode-hook))

(defvar emacs-minimax-commands-projects-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "RET") 'emacs-minimax-commands-projects-select)
    (define-key map (kbd "o") 'emacs-minimax-commands-projects-open)
    (define-key map (kbd "c") 'emacs-minimax-commands-projects-chat)
    (define-key map (kbd "q") 'quit-window)
    map)
  "Keymap for projects mode.")

(defun emacs-minimax-commands-projects-select ()
  "Select project at point."
  (interactive)
  (let ((id (tabulated-list-get-id)))
    (when id
      (setq emacs-minimax-commands-project-id id)
      (message "Selected project: %s" id))))

(defun emacs-minimax-commands-projects-open ()
  "Open project at point."
  (interactive)
  (let ((id (tabulated-list-get-id)))
    (when id
      (setq emacs-minimax-commands-project-id id)
      (emacs-minimax-commands-open-file))))

(defun emacs-minimax-commands-projects-chat ()
  "Chat about project at point."
  (interactive)
  (let ((id (tabulated-list-get-id)))
    (when id
      (setq emacs-minimax-commands-project-id id)
      (emacs-minimax-commands-chat))))

(defun emacs-minimax-commands-show-status ()
  "Show current MiniMax status."
  (interactive)
  (message "MiniMax Status: Project=%s, Conversation=%s"
           (or emacs-minimax-commands-project-id "None")
           (or emacs-minimax-commands-conversation-id "None")))

(defun emacs-minimax-commands--show-files-browser (files)
  "Display FILES in browser buffer."
  (pop-to-buffer "*MiniMax Files*")
  (emacs-minimax-commands-files-mode)
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert "Files in Project\n")
    (insert "===============\n\n")
    (dolist (file files)
      (let ((path (alist-get 'path file))
            (type (alist-get 'file_type file))
            (size (alist-get 'size file)))
        (insert (format "%-40s %-10s %s\n" path type (if size (format "%d bytes" size) "")))))))

(defun emacs-minimax-commands-files-mode ()
  "Major mode for file browser."
  (interactive)
  (kill-all-local-variables)
  (use-local-map emacs-minimax-commands-files-mode-map)
  (setq major-mode 'emacs-minimax-commands-files-mode)
  (setq mode-name "MiniMax Files")
  (run-hooks 'emacs-minimax-commands-files-mode-hook))

(defvar emacs-minimax-commands-files-mode-map
  (let ((map (make-sparse-keymap)))
    (define-key map (kbd "q") 'quit-window)
    map)
  "Keymap for files mode.")

(defun emacs-minimax-commands--show-versions-buffer (versions file-id)
  "Display VERSIONS in buffer for FILE-ID."
  (pop-to-buffer "*MiniMax Versions*")
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert "Version History\n")
    (insert "==============\n\n")
    (dolist (version versions)
      (let ((version-num (alist-get 'version version))
            (created (alist-get 'created_at version))
            (checksum (alist-get 'checksum version)))
        (insert (format "%d - %s (%s...)\n"
                      version-num
                      created
                      (substring checksum 0 8)))))))

(defun emacs-minimax-commands--show-diff-buffer (diff file-id)
  "Display DIFF buffer for FILE-ID."
  (pop-to-buffer (format "*MiniMax Diff (%s)*" file-id))
  (let ((inhibit-read-only t))
    (erase-buffer)
    (insert diff)
    (diff-mode)))

;;; Helper Functions

(defun emacs-minimax-commands-help ()
  "Show MiniMax commands help."
  (interactive)
  (message "MiniMax Commands:
C-c m u - Upload project
C-c m l - List projects  
C-c m c - Chat
C-c m p - Select project
C-c m h - Get history
C-c m s - Show status
C-c m f - Open files
C-c m v - View versions
C-c m d - Compare versions
C-c m r - Refresh projects
C-c m ? - Help"))

(defun emacs-minimax-commands--get-file-id-from-completion ()
  "Get file ID from user completion."
  (message "File ID selection not yet implemented - using current project")
  emacs-minimax-commands-project-id)

(defun emacs-minimax-commands--get-file-versions-sync (file-id)
  "Get file versions synchronously."
  (let ((response nil))
    (request (concat emacs-minimax-commands-api-url "/files/" file-id "/versions")
      :type "GET"
      :headers (emacs-minimax-commands--api-headers)
      :parser 'json-read
      :sync t
      :success (cl-function
                (lambda (&key data &allow-other-keys)
                  (setq response (alist-get 'versions (alist-get 'data data))))))
    response))

;;; Menu Integration

(defvar emacs-minimax-commands-menu
  '("MiniMax"
    ["Upload Project" emacs-minimax-commands-upload-project]
    ["List Projects" emacs-minimax-commands-list-projects]
    ["Open Chat" emacs-minimax-commands-chat]
    ["Select Project" emacs-minimax-commands-select-project]
    ["View History" emacs-minimax-commands-get-history]
    "---"
    ["Open Files" emacs-minimax-commands-open-file]
    ["View Versions" emacs-minimax-commands-view-file-versions]
    ["Compare Versions" emacs-minimax-commands-compare-versions]
    "---"
    ["Show Status" emacs-minimax-commands-show-status]
    ["Refresh Projects" emacs-minimax-commands-refresh-projects]
    ["Help" emacs-minimax-commands-help]))

(easy-menu-define emacs-minimax-commands-menu-definition
  emacs-minimax-commands-mode-map
  "MiniMax commands"
  emacs-minimax-commands-menu)

;;; Minor Mode

(define-minor-mode emacs-minimax-commands-mode
  "Minor mode for MiniMax Agent integration."
  :keymap emacs-minimax-commands-mode-map
  :global t
  :group 'emacs-minimax-commands
  (if emacs-minimax-commands-mode
      (message "MiniMax commands mode enabled")
    (message "MiniMax commands mode disabled")))

;;; Activate on load

(emacs-minimax-commands-mode 1)

(provide 'commands)
;;; commands.el ends here
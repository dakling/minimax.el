;;; upload-functions.el --- MiniMax Project Upload Functions with Projectile Integration -*- lexical-binding: t -*-

;; Copyright (C) 2025 MiniMax Project Contributors

;; Author: MiniMax Upload System
;; Version: 1.0.0
;; Keywords: upload projectile files batch
;; Package-Requires: ((projectile "2.7"))

;; This file is part of MiniMax Upload System.

;; Redistribution and use in source and binary forms, with or without
;; modification, are permitted provided that the following conditions are met:
;;
;; 1. Redistributions of source code must retain the above copyright notice,
;;    this list of conditions and the following disclaimer.
;;
;; 2. Redistributions in binary form must reproduce the above copyright notice,
;;    this list of conditions and the following disclaimer in the documentation
;;    and/or other materials provided with the distribution.

;;; Commentary:

;; This module provides comprehensive file upload functionality integrated with
;; Projectile for efficient project-based uploads. It includes:
;;
;; - Project detection and metadata extraction
;; - File traversal with progress tracking
;; - Batch upload with error handling and retry logic
;; - Progress display and user feedback
;;
;; Usage:
;;   (minimax-upload-project)          ; Upload current project
;;   (minimax-upload-project-files)    ; Interactive file selection
;;   (minimax-upload-directory DIR)    ; Upload specific directory

;;; Code:

(require 'projectile)
(require 'json)
(require 'url)
(require 'url-http)

;; Configuration Variables
(defvar minimax-upload-api-url "https://api.minimax.chat/upload"
  "URL endpoint for MiniMax upload API.")

(defvar minimax-upload-timeout 30
  "Timeout in seconds for upload requests.")

(defvar minimax-upload-max-retries 3
  "Maximum number of retry attempts for failed uploads.")

(defvar minimax-upload-retry-delay 1
  "Delay in seconds between retry attempts.")

(defvar minimax-upload-chunk-size (* 1024 1024)
  "Chunk size in bytes for file uploads.")

(defvar minimax-upload-exclude-patterns
  '(".git/" ".svn/" ".hg/" "node_modules/" "__pycache__/"
    ".DS_Store" "*.tmp" "*.log" ".projectile" ".projectile-cache.eld")
  "File patterns to exclude from uploads.")

(defvar minimax-upload-include-patterns
  '("*.el" "*.py" "*.js" "*.ts" "*.html" "*.css" "*.md" "*.txt"
    "*.json" "*.xml" "*.yaml" "*.yml" "*.sh" "*.bash" "*.zsh")
  "File patterns to include in uploads by default.")

(defvar minimax-upload-progress-callback nil
  "Callback function for progress updates. Called with (current total message).")

;; Internal State
(defvar minimax-upload--session-id nil
  "Current upload session identifier.")

(defvar minimax-upload--project-root nil
  "Current project root directory.")

(defvar minimax-upload--project-files nil
  "List of files in current project.")

(defvar minimax-upload--upload-stats nil
  "Upload statistics (successes, failures, retries, etc.).")

;; Progress Tracking
(defvar minimax-upload--progress-start-time nil
  "Start time of current upload session.")

(defvar minimax-upload--progress-total-files 0
  "Total number of files to upload.")

(defvar minimax-upload--progress-uploaded-files 0
  "Number of files successfully uploaded.")

(defvar minimax-upload--progress-failed-files 0
  "Number of files that failed to upload.")

(defvar minimax-upload--progress-total-size 0
  "Total size in bytes of files to upload.")

(defvar minimax-upload--progress-uploaded-size 0
  "Total size in bytes of uploaded files.")

;; Helper Functions

(defun minimax-upload--log (level &rest args)
  "Log a message with LEVEL and ARGS."
  (let ((timestamp (format-time-string "%Y-%m-%d %H:%M:%S"))
        (message (apply 'format args)))
    (message "[minimax-upload %s %s] %s" timestamp level message)))

(defun minimax-upload--match-pattern (file patterns)
  "Check if FILE matches any of the given PATTERNS."
  (when patterns
    (or (string-match (regexp-opt patterns 'symbols) file)
        (member file patterns))))

(defun minimax-upload--should-exclude-file (file relative-path project-root)
  "Determine if FILE should be excluded from upload.
FILE is the full path, RELATIVE-PATH is relative to PROJECT-ROOT."
  (or
   ;; Check exclude patterns
   (minimax-upload--match-pattern (file-name-nondirectory file) 
                                  minimax-upload-exclude-patterns)
   (minimax-upload--match-pattern relative-path 
                                  minimax-upload-exclude-patterns)
   ;; Exclude directories
   (file-directory-p file)))

(defun minimax-upload--should-include-file (file)
  "Check if FILE should be included in upload based on include patterns."
  (if minimax-upload-include-patterns
      (minimax-upload--match-pattern (file-name-nondirectory file)
                                     minimax-upload-include-patterns)
    t))

(defun minimax-upload--format-bytes (bytes)
  "Format BYTES into human readable string."
  (cond
   ((>= bytes (* 1024 1024 1024)) (format "%.1f GB" (/ bytes 1024.0 1024.0 1024.0)))
   ((>= bytes (* 1024 1024)) (format "%.1f MB" (/ bytes 1024.0 1024.0)))
   ((>= bytes 1024) (format "%.1f KB" (/ bytes 1024.0)))
   (t (format "%d B" bytes))))

(defun minimax-upload--calculate-file-hash (file)
  "Calculate SHA-256 hash for FILE."
  (with-temp-buffer
    (let ((coding-system-for-read 'binary))
      (insert-file-contents-literally file nil nil nil t)
      (secure-hash 'sha256 (current-buffer)))))

(defun minimax-upload--estimate-upload-speed (start-time bytes)
  "Calculate upload speed given START-TIME and BYTES uploaded."
  (let ((elapsed (time-subtract (current-time) start-time)))
    (if (and elapsed (> (float-time elapsed) 0))
        (/ bytes (float-time elapsed))
      0)))

;; Project Detection and Metadata

(defun minimax-upload--get-project-root ()
  "Get the current project root using Projectile."
  (let ((root (projectile-project-root)))
    (unless root
      (error "No Projectile project detected. Navigate to a project directory or create one."))
    (file-name-as-directory (expand-file-name root))))

(defun minimax-upload--get-project-metadata (project-root)
  "Extract metadata from PROJECT-ROOT."
  (let* ((git-dir (expand-file-name ".git/" project-root))
         (git-exists (file-directory-p git-dir))
         (project-name (file-name-nondirectory 
                       (directory-file-name project-root)))
         (remote-url nil))
    ;; Try to get git remote URL
    (when git-exists
      (with-temp-buffer
        (when (zerop (call-process "git" nil t nil "config" "--get" "remote.origin.url"))
          (goto-char (point-min))
          (setq remote-url (string-trim (buffer-string))))))
    `((project-name . ,project-name)
      (project-root . ,project-root)
      (git-remote-url . ,remote-url)
      (project-type . ,(or (projectile-project-type) "unknown"))
      (detected-at . ,(current-time-string)))))

(defun minimax-upload--enumerate-project-files (project-root)
  "Enumerate all files in PROJECT-ROOT using Projectile."
  (let ((files nil)
        (raw-files (projectile-current-project-files)))
    (dolist (relative-file raw-files)
      (let ((full-path (expand-file-name relative-file project-root)))
        (unless (minimax-upload--should-exclude-file full-path relative-file project-root)
          (when (minimax-upload--should-include-file full-path)
            (push (cons relative-file full-path) files)))))
    (nreverse files)))

;; Progress Display

(defun minimax-upload--update-progress (current total &optional message)
  "Update upload progress display.
CURRENT is current file count, TOTAL is total file count.
Optional MESSAGE provides additional status information."
  (setq minimax-upload--progress-uploaded-files current)
  (setq minimax-upload--progress-total-files total)
  
  (when minimax-upload-progress-callback
    (funcall minimax-upload-progress-callback current total message))
  
  (let* ((percent (/ (* current 100.0) total))
         (speed (minimax-upload--estimate-upload-speed 
                minimax-upload--progress-start-time
                minimax-upload--progress-uploaded-size))
         (eta (if (> speed 0)
                  (let ((remaining (- minimax-upload--progress-total-size 
                                    minimax-upload--progress-uploaded-size)))
                    (/ remaining speed))
                0)))
    (minimax-upload--log "INFO" "Progress: %d/%d (%.1f%%) - %s"
                        current total percent
                        (if (> speed 0)
                            (format "Speed: %s/s, ETA: %.0fs"
                                   (minimax-upload--format-bytes speed)
                                   eta)
                          "Speed: calculating..."))))

;; Network Communication

(defun minimax-upload--create-session (project-metadata)
  "Create upload session with server using PROJECT-METADATA.
Returns session ID on success, nil on failure."
  (let* ((url-request-method "POST")
         (url-request-headers '(("Content-Type" . "application/json")))
         (url-request-data (json-encode project-metadata))
         (response nil)
         (success nil))
    
    (minimax-upload--log "INFO" "Creating upload session...")
    
    (condition-case err
        (let ((url-max-redirections 0))
          (with-current-buffer
              (url-retrieve-synchronously minimax-upload-api-url url-request-timeout t)
            (goto-char (point-min))
            (search-forward "\n\n")
            (let* ((json-data (json-read-from-string (buffer-substring (point) (point-max))))
                   (session-id (alist-get 'session_id json-data)))
              (when session-id
                (setq response json-data)
                (setq success t)
                (minimax-upload--log "INFO" "Session created: %s" session-id)))))
      (error (minimax-upload--log "ERROR" "Failed to create session: %s" err)))
    
    (when success
      (setq minimax-upload--session-id (alist-get 'session_id response))
      response)))

(defun minimax-upload--upload-file (session-id file-path relative-path)
  "Upload single FILE-PATH with RELATIVE-PATH using SESSION-ID.
Returns t on success, nil on failure."
  (let* ((url-request-method "POST")
         (url-request-headers `(("Session-ID" . ,session-id)
                               ("Content-Type" . "application/octet-stream")))
         (url-request-data (with-temp-buffer
                            (let ((coding-system-for-read 'binary))
                              (insert-file-contents-literally file-path)
                              (current-buffer))))
         (max-retries minimax-upload-max-retries)
         (retry-count 0)
         (success nil))
    
    (while (and (< retry-count max-retries) (not success))
      (condition-case err
          (let* ((response-buffer (url-retrieve-synchronously 
                                  (concat minimax-upload-api-url "/file") 
                                  url-request-timeout t))
                 (result nil))
            (when response-buffer
              (with-current-buffer response-buffer
                (goto-char (point-min))
                (search-forward "\n\n")
                (let ((json-data (json-read-from-string 
                                (buffer-substring (point) (point-max)))))
                  (setq result (alist-get 'success json-data)))))
            (when result
              (setq success t)
              (minimax-upload--log "INFO" "Uploaded: %s" relative-path)
              (let ((file-size (nth 7 (file-attributes file-path))))
                (when file-size
                  (setq minimax-upload--progress-uploaded-size 
                        (+ minimax-upload--progress-uploaded-size file-size))))))
        (error (progn
                (setq retry-count (1+ retry-count))
                (minimax-upload--log "WARNING" "Upload failed for %s (attempt %d): %s"
                                    relative-path retry-count err)
                (when (< retry-count max-retries)
                  (sleep-for minimax-upload-retry-delay))))))
    success))

(defun minimax-upload--finalize-session (session-id)
  "Finalize upload SESSION-ID and get summary."
  (let ((url-request-method "POST")
        (url-request-headers '(("Content-Type" . "application/json")))
        (url-request-data (json-encode `(("action" . "finalize"))))
        (result nil))
    
    (minimax-upload--log "INFO" "Finalizing upload session...")
    
    (condition-case err
        (with-current-buffer
            (url-retrieve-synchronously (concat minimax-upload-api-url "/finalize") 
                                       url-request-timeout t)
          (goto-char (point-min))
          (search-forward "\n\n")
          (let ((json-data (json-read-from-string 
                          (buffer-substring (point) (point-max)))))
            (setq result json-data)
            (minimax-upload--log "INFO" "Upload finalized: %s" 
                               (alist-get 'message json-data))))
      (error (minimax-upload--log "ERROR" "Failed to finalize session: %s" err)))
    
    result))

;; Core Upload Functions

;;;###autoload
(defun minimax-upload-project ()
  "Upload the current Projectile project.
This is the main entry point for uploading projects."
  (interactive)
  (let ((project-root (minimax-upload--get-project-root)))
    (setq minimax-upload--project-root project-root)
    (minimax-upload--log "INFO" "Starting upload for project: %s" project-root)
    
    ;; Initialize statistics
    (setq minimax-upload--progress-start-time (current-time))
    (setq minimax-upload--progress-uploaded-files 0)
    (setq minimax-upload--progress-failed-files 0)
    (setq minimax-upload--progress-total-size 0)
    (setq minimax-upload--progress-uploaded-size 0)
    
    ;; Get project metadata
    (let ((project-metadata (minimax-upload--get-project-metadata project-root)))
      (minimax-upload--log "INFO" "Project metadata: %s" project-metadata)
      
      ;; Create upload session
      (let ((session-response (minimax-upload--create-session project-metadata)))
        (when session-response
          (minimax-upload-project-internal session-response)
          ;; Finalize session
          (minimax-upload--finalize-session minimax-upload--session-id)
          (minimax-upload--print-summary))))))

(defun minimax-upload-project-internal (session-response)
  "Internal function to perform the actual project upload.
Takes SESSION-RESPONSE from session creation."
  ;; Enumerate project files
  (setq minimax-upload--project-files 
        (minimax-upload--enumerate-project-files minimax-upload--project-root))
  
  (let* ((total-files (length minimax-upload--project-files))
         (total-size (apply '+ (mapcar 
                              (lambda (file-pair)
                                (or (nth 7 (file-attributes (cdr file-pair))) 0))
                              minimax-upload--project-files))))
    
    (setq minimax-upload--progress-total-files total-files)
    (setq minimax-upload--progress-total-size total-size)
    
    (minimax-upload--log "INFO" "Found %d files to upload (total size: %s)"
                        total-files (minimax-upload--format-bytes total-size))
    
    ;; Upload files in batch
    (let ((current-file 0))
      (dolist (file-pair minimax-upload--project-files)
        (setq current-file (1+ current-file))
        (let* ((relative-path (car file-pair))
               (full-path (cdr file-pair)))
          (minimax-upload--update-progress 
           (1- current-file) total-files 
           (format "Uploading: %s" relative-path))
          
          ;; Upload the file
          (if (minimax-upload--upload-file 
               minimax-upload--session-id full-path relative-path)
              (setq minimax-upload--progress-uploaded-files current-file)
            (progn
              (setq minimax-upload--progress-failed-files 
                    (1+ minimax-upload--progress-failed-files))
              (minimax-upload--log "ERROR" "Failed to upload: %s" relative-path))))))
    
    ;; Update final progress
    (minimax-upload--update-progress total-files total-files "Upload complete")))

;;;###autoload
(defun minimax-upload-directory (directory)
  "Upload all files in DIRECTORY as a project."
  (interactive "DUpload directory: ")
  (let ((expanded-dir (expand-file-name directory)))
    (unless (file-directory-p expanded-dir)
      (error "Directory does not exist: %s" expanded-dir))
    
    ;; Temporarily change to directory and use existing upload logic
    (let ((default-directory expanded-dir)
          (projectile-mode-line-project-name "MINIMAX"))
      ;; Fake a Projectile project root
      (let ((projectile-project-root expanded-dir))
        (minimax-upload-project)))))

;;;###autoload
(defun minimax-upload-project-files (&optional pattern)
  "Interactive upload of project files matching PATTERN.
If PATTERN is nil, prompts user to select files."
  (interactive)
  (let ((project-root (minimax-upload--get-project-root)))
    (minimax-upload--log "INFO" "Interactive file selection for project: %s" project-root)
    
    (let* ((all-files (minimax-upload--enumerate-project-files project-root))
           (filtered-files (if pattern
                              (cl-remove-if-not 
                               (lambda (file-pair)
                                 (string-match pattern (car file-pair)))
                               all-files)
                            all-files))
           (selected-files (completing-read-multiple 
                           "Select files to upload (comma-separated, space for completion): "
                           (mapcar 'car filtered-files) nil t)))
      
      (when selected-files
        (let* ((session-id (minimax-upload--create-session 
                           (minimax-upload--get-project-metadata project-root)))
               (upload-count 0))
          (dolist (file-pattern selected-files)
            (let ((matching-files (cl-remove-if-not 
                                  (lambda (file-pair)
                                    (string-match file-pattern (car file-pair)))
                                  filtered-files)))
              (dolist (file-pair matching-files)
                (let* ((relative-path (car file-pair))
                       (full-path (cdr file-pair)))
                  (when (minimax-upload--upload-file session-id full-path relative-path)
                    (setq upload-count (1+ upload-count)))))))
          (minimax-upload--finalize-session session-id)
          (message "Uploaded %d files" upload-count))))))

;; Summary and Reporting

(defun minimax-upload--print-summary ()
  "Print upload summary statistics."
  (let* ((elapsed-time (time-subtract (current-time) minimax-upload--progress-start-time))
         (elapsed-seconds (float-time elapsed-time))
         (success-rate (/ (* minimax-upload--progress-uploaded-files 100.0) 
                         (max minimax-upload--progress-total-files 1)))
         (speed (/ minimax-upload--progress-uploaded-size elapsed-seconds)))
    
    (message "\n=== MiniMax Upload Summary ===")
    (message "Files: %d/%d (%.1f%% success)"
            minimax-upload--progress-uploaded-files
            minimax-upload--progress-total-files
            success-rate)
    (message "Data: %s/%s uploaded"
            (minimax-upload--format-bytes minimax-upload--progress-uploaded-size)
            (minimax-upload--format-bytes minimax-upload--progress-total-size))
    (message "Failed: %d files" minimax-upload--progress-failed-files)
    (message "Duration: %.1f seconds" elapsed-seconds)
    (message "Average speed: %s/s" (minimax-upload--format-bytes speed))
    (message "Project: %s" minimax-upload--project-root)
    (message "==============================\n")))

;; Utility Functions

;;;###autoload
(defun minimax-upload-show-stats ()
  "Display current upload statistics."
  (interactive)
  (when minimax-upload--session-id
    (message "Current session: %s" minimax-upload--session-id))
  (when minimax-upload--project-root
    (message "Project: %s" minimax-upload--project-root))
  (message "Progress: %d/%d files uploaded"
          minimax-upload--progress-uploaded-files
          minimax-upload--progress-total-files)
  (message "Data: %s/%s"
          (minimax-upload--format-bytes minimax-upload--progress-uploaded-size)
          (minimax-upload--format-bytes minimax-upload--progress-total-size)))

(provide 'upload-functions)

;;; upload-functions.el ends here

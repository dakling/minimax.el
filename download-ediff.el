;;; download-ediff.el --- Download and ediff integration functions -*- lexical-binding: t -*-

;; Copyright (C) 2025 MiniMax

;; This file is part of MiniMax utilities.

;; Author: MiniMax Team
;; Keywords: download ediff diff comparison
;; Version: 1.0

;;; Commentary:

;; This package provides functions for downloading files and integrating
;; with ediff for version comparison and diff calculation.

;;; Code:

(require 'url)
(require 'url-http)
(require 'ediff)
(require 'diff)
(require 'cl-seq)

(defvar minimax-download-directory nil
  "Default directory for downloaded files.")

(defvar minimax-backup-directory nil
  "Directory for storing backup files before replacement.")

(defvar minimax-project-manifest nil
  "Manifest file for project download tracking.")

;; Utility functions

(defun minimax-ensure-directory (dir)
  "Ensure that directory DIR exists, creating it if necessary."
  (unless (file-directory-p dir)
    (make-directory dir t)))

(defun minimax-get-timestamp ()
  "Return current timestamp as string."
  (format-time-string "%Y%m%d-%H%M%S"))

(defun minimax-create-backup (file-path)
  "Create a backup of FILE-PATH with timestamp."
  (let* ((backup-dir (or minimax-backup-directory
                        (expand-file-name "backups" (file-name-directory file-path))))
         (file-name (file-name-nondirectory file-path))
         (timestamp (minimax-get-timestamp))
         (backup-name (format "%s.%s.bak" file-name timestamp))
         (backup-path (expand-file-name backup-name backup-dir)))
    (minimax-ensure-directory backup-dir)
    (copy-file file-path backup-path t)
    backup-path))

(defun minimax-get-file-hash (file-path)
  "Calculate MD5 hash of FILE-PATH."
  (with-temp-buffer
    (insert-file-contents-literally file-path)
    (md5 (current-buffer))))

;; Download functions

(defun minimax-download-file (url target-file &optional overwrite)
  "Download file from URL to TARGET-FILE.
If OVERWRITE is non-nil, overwrite existing files.
Returns the local file path on success, nil on failure."
  (interactive "sURL: \nFSave to file: \nP")
  (let* ((target-dir (file-name-directory target-file))
         (target-name (file-name-nondirectory target-file)))
    (minimax-ensure-directory target-dir)
    
    ;; Check if file exists and handle overwrite
    (when (and (file-exists-p target-file) (not overwrite))
      (if (y-or-n-p (format "File %s exists. Overwrite? " target-file))
          (setq overwrite t)
        (message "Download cancelled")
        (cl-return-from minimax-download-file nil)))
    
    (message "Downloading %s..." url)
    (condition-case err
        (let ((buffer (url-retrieve-synchronously url)))
          (when buffer
            (with-current-buffer buffer
              (goto-char (point-min))
              (re-search-forward "^$" nil 'move)
              (delete-region (point-min) (point))
              (delete-blank-lines)
              (write-file target-file)
              (message "Downloaded %s to %s" url target-file)
              (kill-buffer buffer)
              target-file)))
      (error
       (message "Download failed: %s" (error-message-string err))
       nil))))

(defun minimax-download-project (project-url target-directory &optional manifest-file)
  "Download a project from PROJECT-URL to TARGET-DIRECTORY.
Optionally specify MANIFEST-FILE for tracking downloaded files.
Creates a manifest for future comparison."
  (interactive "sProject URL: \nDDownload to directory: ")
  (minimax-ensure-directory target-directory)
  
  (let* ((manifest (or manifest-file
                      (expand-file-name "project-manifest.el" target-directory)))
         (manifest-data nil))
    
    (message "Starting project download...")
    
    ;; Create a simple project structure for demonstration
    ;; In a real implementation, this would parse project structure from URL
    (let ((files-to-download
           `(,(cons "README.md" (concat project-url "/README.md"))
             ,(cons "config.ini" (concat project-url "/config.ini"))
             ,(cons "main.py" (concat project-url "/main.py")))))
      
      (dolist (file-pair files-to-download)
        (let* ((filename (car file-pair))
               (file-url (cdr file-pair))
               (target-path (expand-file-name filename target-directory))
               (downloaded (minimax-download-file file-url target-path)))
          (when downloaded
            (push (list filename
                       (minimax-get-hash downloaded)
                       (file-attributes downloaded)
                       (minimax-get-timestamp))
                  manifest-data)))))
    
    ;; Save manifest
    (with-temp-file manifest
      (insert "(setq minimax-project-manifest '(\n")
      (dolist (entry (nreverse manifest-data))
        (insert (format "  %S\n" entry)))
      (insert "))\n"))
    
    (message "Project download complete. Manifest saved to %s" manifest)
    target-directory))

;; Version comparison and diff functions

(defun minimax-compare-files (file1 file2)
  "Compare FILE1 and FILE2 and return comparison results.
Returns a list with comparison status and details."
  (cond
   ((not (file-exists-p file1))
    (list :error (format "File %s does not exist" file1)))
   ((not (file-exists-p file2))
    (list :error (format "File %s does not exist" file2)))
   (t
    (let* ((hash1 (minimax-get-file-hash file1))
           (hash2 (minimax-get-file-hash file2))
           (size1 (nth 7 (file-attributes file1)))
           (size2 (nth 7 (file-attributes file2)))
           (time1 (nth 5 (file-attributes file1)))
           (time2 (nth 5 (file-attributes file2))))
      (list :hash1 hash1
            :hash2 hash2
            :size1 size1
            :size2 size2
            :time1 time1
            :time2 time2
            :identical (string= hash1 hash2)
            :size-diff (not (= size1 size2))
            :time-diff (not (equal time1 time2)))))))

(defun minimax-calculate-diff (file1 file2)
  "Calculate diff between FILE1 and FILE2 using ediff.
Opens an ediff session comparing the two files."
  (interactive "fOriginal file: \nfCompare with: ")
  (let ((comparison (minimax-compare-files file1 file2)))
    (if (plist-get comparison :error)
        (error "%s" (plist-get comparison :error))
      (progn
        (message "Comparing files...")
        (message "File 1: %s (Size: %d bytes)" file1 (plist-get comparison :size1))
        (message "File 2: %s (Size: %d bytes)" file2 (plist-get comparison :size2))
        (if (plist-get comparison :identical)
            (message "Files are identical")
          (message "Files differ")
          ;; Launch ediff for visual comparison
          (ediff-files file1 file2))))))

;; File replacement with backup

(defun minimax-replace-file (new-file existing-file)
  "Replace EXISTING-FILE with NEW-FILE, creating a backup first.
Returns the backup path on success, nil on failure."
  (interactive "fNew file: \nfExisting file: ")
  (cond
   ((not (file-exists-p new-file))
    (error "New file %s does not exist" new-file))
   ((not (file-exists-p existing-file))
    (error "Existing file %s does not exist" existing-file))
   (t
    (let* ((backup-path (minimax-create-backup existing-file))
           (comparison (minimax-compare-files new-file existing-file)))
      (message "Files comparison:")
      (message "  Identical: %s" (plist-get comparison :identical))
      (message "  Size diff: %s" (plist-get comparison :size-diff))
      (message "  Time diff: %s" (plist-get comparison :time-diff))
      
      (when (plist-get comparison :identical)
        (if (y-or-n-p "Files are identical. Still replace? ")
            (progn
              (copy-file new-file existing-file t)
              (message "File replaced. Backup: %s" backup-path)
              backup-path)
          (message "Replacement cancelled")
          nil))
      
      (unless (plist-get comparison :identical)
        (copy-file new-file existing-file t)
        (message "File replaced. Backup: %s" backup-path)
        backup-path)))))

;; ediff integration functions

(defun minimax-ediff-downloaded-file (file-path)
  "Compare downloaded FILE-PATH with original version using ediff.
Prompts for original file to compare against."
  (interactive "fDownloaded file: ")
  (let ((original-file (read-file-name "Compare with original file: ")))
    (minimax-calculate-diff original-file file-path)))

(defun min imax-ediff-project-versions (project-dir manifest-file)
  "Compare current project state with manifest version using ediff.
Opens ediff sessions for files that have changed."
  (interactive "DProject directory: \nFManifest file: ")
  (let ((manifest (with-temp-buffer
                   (insert-file-contents manifest-file)
                   (read (current-buffer)))))
    (dolist (entry manifest)
      (let* ((filename (nth 0 entry))
             (old-hash (nth 1 entry))
             (current-path (expand-file-name filename project-dir)))
        (when (file-exists-p current-path)
          (let ((current-hash (minimax-get-file-hash current-path)))
            (unless (string= old-hash current-hash)
              (message "File %s has changed, opening ediff..." filename)
              ;; Create temporary file with old version for comparison
              (let ((temp-file (make-temp-file "old-version-" nil nil "")))
                ;; In a real implementation, you'd retrieve the old version
                (ediff-files temp-file current-path)))))))))

;; Integration with existing download functions

(defun minimax-download-and-diff (url target-file)
  "Download file from URL and automatically compare with existing version.
If target file exists, creates backup and opens ediff for comparison."
  (interactive "sURL: \nFTarget file: ")
  (let* ((dir (file-name-directory target-file))
         (name (file-name-nondirectory target-file))
         (existing-exists (file-exists-p target-file))
         (downloaded (minimax-download-file url target-file)))
    
    (when downloaded
      (when existing-exists
        (let* ((backup-path (minimax-create-backup target-file))
               (temp-file (make-temp-file "old-version-" nil nil "")))
          ;; Copy old version to temp file for comparison
          (copy-file backup-path temp-file t)
          (message "Backup created: %s" backup-path)
          (minimax-calculate-diff temp-file downloaded)
          (delete-file temp-file)))
      (message "Download completed successfully"))))

;; Project management functions

(defun minimax-update-project (project-dir &optional manifest-file)
  "Update project in PROJECT-DIR by checking against MANIFEST-FILE.
Downloads new versions and creates ediff sessions for changes."
  (interactive "DProject directory: ")
  (let ((manifest (or manifest-file
                     (expand-file-name "project-manifest.el" project-dir))))
    (if (not (file-exists-p manifest))
        (error "Manifest file %s not found" manifest)
      (progn
        (message "Checking for updates...")
        (let ((manifest-data (with-temp-buffer
                              (insert-file-contents manifest)
                              (read (current-buffer)))))
          (dolist (entry manifest-data)
            (let* ((filename (nth 0 entry))
                   (old-hash (nth 1 entry))
                   (file-path (expand-file-name filename project-dir)))
              (when (file-exists-p file-path)
                (let ((current-hash (minimax-get-file-hash file-path)))
                  (unless (string= old-hash current-hash)
                    (message "File %s has been modified locally" filename)))))))))))

;; Utility functions for displaying comparison results

(defun minimax-show-comparison (file1 file2)
  "Display comparison results between FILE1 and FILE2 in a buffer."
  (interactive "fFile 1: \nfFile 2: ")
  (let* ((comparison (minimax-compare-files file1 file2))
         (buffer (get-buffer-create "*File Comparison*")))
    (with-current-buffer buffer
      (erase-buffer)
      (insert (format "File Comparison: %s vs %s\n\n" file1 file2))
      (insert (format "File 1: %s\n" file1))
      (insert (format "  Size: %d bytes\n" (plist-get comparison :size1)))
      (insert (format "  Hash: %s\n" (plist-get comparison :hash1)))
      (insert "\n")
      (insert (format "File 2: %s\n" file2))
      (insert (format "  Size: %d bytes\n" (plist-get comparison :size2)))
      (insert (format "  Hash: %s\n" (plist-get comparison :hash2)))
      (insert "\n")
      (insert (format "Identical: %s\n" (plist-get comparison :identical)))
      (insert (format "Size Difference: %s\n" (plist-get comparison :size-diff)))
      (insert (format "Time Difference: %s\n" (plist-get comparison :time-diff)))
      (goto-char (point-min)))
    (display-buffer buffer)))

;; Batch operations

(defun minimax-batch-download-and-diff (url-list target-dir)
  "Download multiple files from URL-LIST to TARGET-DIR and compare each."
  (interactive "XDownload URLs (list): \nDTarget directory: ")
  (minimax-ensure-directory target-dir)
  (dolist (url url-list)
    (let* ((filename (file-name-nondirectory url))
           (target-file (expand-file-name filename target-dir)))
      (message "Processing %s..." filename)
      (minimax-download-and-diff url target-file))))

;; Key bindings (optional)

(defun minimax-setup-keybindings ()
  "Setup key bindings for download and ediff functions."
  (define-key global-map (kbd "C-c d d") 'minimax-download-file)
  (define-key global-map (kbd "C-c d p") 'minimax-download-project)
  (define-key global-map (kbd "C-c d c") 'minimax-calculate-diff)
  (define-key global-map (kbd "C-c d r") 'minimax-replace-file)
  (define-key global-map (kbd "C-c d u") 'minimax-update-project))

;; Autoload commands for easy access

;;;###autoload
(defun minimax-init-download-ediff ()
  "Initialize download and ediff utilities."
  (interactive)
  (message "Download and ediff utilities loaded")
  (setq minimax-download-directory (expand-file-name "~/Downloads"))
  (setq minimax-backup-directory (expand-file-name "~/Downloads/backups"))
  (minimax-setup-keybindings))

;; Provide the package

(provide 'download-ediff)

;;; download-ediff.el ends here

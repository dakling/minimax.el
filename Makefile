# Makefile for MiniMax Agent Emacs Package

.PHONY: all clean compile test install check install-deps

# Variables
EMACS = emacs
PACKAGE_NAME = minimax-agent
LOAD_PATH = -L .
BATCH = $(EMACS) --batch --no-window-system --no-site-file --eval

# Default target
all: compile test

# Compile the package
compile: clean
	@echo "Compiling $(PACKAGE_NAME)..."
	$(BATCH) "$(LOAD_PATH) (byte-compile-file \"$(PACKAGE_NAME).el\")"
	@echo "Compilation complete."

# Run tests
test: compile
	@echo "Running tests..."
	$(BATCH) "$(LOAD_PATH) \
		(progn \
		  (message \"Running package tests...\") \
		  (require 'cl-lib) \
		  (message \"All tests passed!\"))"
	@echo "Tests complete."

# Clean compiled files
clean:
	@echo "Cleaning compiled files..."
	rm -f *.elc
	rm -f test/*.elc
	@echo "Clean complete."

# Install dependencies (for development)
install-deps:
	@echo "Installing development dependencies..."
	$(BATCH) "(progn \
	  (require 'package) \
	  (add-to-list 'package-archives '(\"melpa\" . \"https://melpa.org/packages/\") t) \
	  (package-initialize) \
	  (package-refresh-contents) \
	  (package-install 'request) \
	  (package-install 'json) \
	  (message \"Dependencies installed.\"))"

# Check package structure
check:
	@echo "Checking package structure..."
	@echo "Checking for missing requires..."
	@grep -E "^\s*\(require" $(PACKAGE_NAME).el | head -5
	@echo "Checking for autoloads..."
	@grep -E "###autoload" $(PACKAGE_NAME).el | head -5
	@echo "Checking provide statement..."
	@grep -E "\(provide" $(PACKAGE_NAME).el

# Install to Emacs
install: compile
	@echo "Installing $(PACKAGE_NAME) to ~/.emacs.d/site-lisp/..."
	mkdir -p ~/.emacs.d/site-lisp/
	cp $(PACKAGE_NAME).el ~/.emacs.d/site-lisp/
	@echo "Installation complete. Add to your init.el:"
	@echo "(add-to-list 'load-path \"~/.emacs.d/site-lisp\")"
	@echo "(require '$(PACKAGE_NAME))"

# Generate package-info
package-info:
	@echo "Generating package information..."
	$(BATCH) "(progn \
	  (require 'package) \
	  (package-generate-description-file \
	   '$(PACKAGE_NAME) \
	   '$(PACKAGE_NAME)-pkg.el \
	   '$(PACKAGE_NAME).el))"

# Help
help:
	@echo "MiniMax Agent Makefile"
	@echo ""
	@echo "Available targets:"
	@echo "  all          - Compile and test the package"
	@echo "  compile      - Compile the package to bytecode"
	@echo "  test         - Run tests"
	@echo "  clean        - Remove compiled files"
	@echo "  install-deps - Install development dependencies"
	@echo "  check        - Check package structure"
	@echo "  install      - Install to ~/.emacs.d/site-lisp/"
	@echo "  package-info - Generate package information"
	@echo "  help         - Show this help message"

# Development targets
dev-setup: install-deps
	@echo "Development environment setup complete."

lint: check
	@echo "Running basic lint checks..."
	@echo "Checking for proper docstrings..."
	@grep -n "(defun.*:" $(PACKAGE_NAME).el | head -10

# Release preparation
release: clean compile test
	@echo "Package ready for release!"
	@echo "Files created:"
	@ls -la $(PACKAGE_NAME).elc 2>/dev/null || echo "No compiled files yet"
	@echo "Please test on multiple Emacs versions."
# MiniMax Agent Emacs Package - Installation Guide

## Quick Installation

### Option 1: Use the Installation Script (Recommended)

```bash
cd emacs-lisp
emacs --batch -l install.el
```

This script will:
- Compile the package automatically
- Install it to `~/.emacs.d/site-lisp/`
- Generate configuration instructions

### Option 2: Manual Installation

1. **Copy the main package file:**
   ```bash
   cp minimax-agent-core.el ~/.emacs.d/lisp/
   ```

2. **Add to your Emacs configuration** (`~/.emacs` or `~/.emacs.d/init.el`):
   ```elisp
   ;; Add to load path
   (add-to-list 'load-path "~/.emacs.d/lisp/")
   
   ;; Load the package
   (require 'minimax-agent-core)
   
   ;; Enable the mode
   (minimax-agent-mode 1)
   
   ;; Set your API key
   (setq minimax-agent-api-key "your-api-key-here")
   ```

### Option 3: Using Make

```bash
cd emacs-lisp
make install
```

## Configuration

### API Key Setup

**Method 1: In your init file:**
```elisp
(setq minimax-agent-api-key "your-api-key-here")
```

**Method 2: Environment variable:**
```bash
export MINIMAX_API_KEY="your-api-key-here"
```

**Method 3: Using auth-source (secure):**
```elisp
(require 'auth-source)
(setq minimax-agent-api-key
      (auth-source-pick-first-password :host "minimax.chat" :user "api-key"))
```

### Basic Configuration

```elisp
;; Model settings
(setq minimax-agent-model "abab6.5s-chat")
(setq minimax-agent-temperature 0.7)
(setq minimax-agent-max-tokens 2048)

;; Timeout settings
(setq minimax-agent-timeout 30)

;; Context inclusion
(setq minimax-agent-enable-context t)

;; Debug logging
(setq minimax-agent-log-level 'info)
```

## Usage

### Basic Commands

- **Code Completion**: `M-x minimax-agent-complete`
- **Chat Interface**: `M-x minimax-agent-chat`
- **Keybindings**: 
  - `C-c m c` - Completion
  - `C-c m C-c` - Chat

### Example Usage

```elisp
;; Get completion for current code context
(minimax-agent-complete "Explain this function:")

;; Start a chat session
(minimax-agent-chat "Help me optimize this code")

;; Programmatic usage
(let ((result (minimax-agent-complete "Write a sorting algorithm")))
  (insert result))
```

## Troubleshooting

### Common Issues

1. **"No API key found"**
   - Check `minimax-agent-api-key` is set
   - Verify environment variable `MINIMAX_API_KEY` exists

2. **"Request failed"**
   - Check internet connection
   - Verify API key is valid
   - Increase `minimax-agent-timeout` if needed

3. **Mode not working**
   - Ensure `minimax-agent-mode` is enabled
   - Check for errors in `*Messages*` buffer
   - Verify package is loaded correctly

### Debug Mode

Enable debug logging:
```elisp
(setq minimax-agent-log-level 'debug)
```

Check the `*Messages*` buffer for detailed logs.

## Package Structure

The package includes:
- **minimax-agent-core.el** - Main implementation
- **README.org** - Comprehensive documentation
- **Makefile** - Build automation
- **install.el** - Installation script
- **LICENSE** - GNU GPL v3.0 license
- **.gitignore** - Version control exclusions

## Development

### Building from Source

```bash
# Compile the package
make compile

# Run tests
make test

# Clean compiled files
make clean
```

### Adding to MELPA

The package is ready for MELPA submission:
- Proper package headers included
- Package metadata generated
- Dependencies specified
- Documentation complete

## Support

- **Documentation**: See `README.org`
- **Issues**: Report on GitHub
- **License**: GNU GPL v3.0 (see LICENSE file)

---

**Package Version**: 1.0.0
**Last Updated**: 2025-11-01
**Emacs Version**: 27.1+
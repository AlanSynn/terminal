" ~/.config/nvim/init.vim - managed by workstation-bootstrap (chezmoi).
" Neovim shares ~/.vimrc (and the Catppuccin package in ~/.config/vim) with Vim.
set runtimepath^=~/.vim runtimepath+=~/.vim/after
let &packpath = &runtimepath
source ~/.vimrc

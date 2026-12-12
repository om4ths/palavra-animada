#!/bin/bash
# Instalador do servidor da Palavra Animada (Oracle, Ubuntu, ARM ou x86).
# Uso, no terminal do servidor:
#   bash <(curl -fsSL https://raw.githubusercontent.com/om4ths/palavra-animada/main/instalar.sh)
# Não contém senhas nem chaves. Pode ser rodado de novo sem problema.
set -u
BASE="$HOME/palavra"; REPO="$BASE/biblia-videos"; VENV="$BASE/venv"
mkdir -p "$BASE"
LOG="$BASE/instalacao.log"; exec > >(tee -a "$LOG") 2>&1
passo() { echo; echo "================ $1"; }
falhou() { echo "!! $1"; FALHAS="${FALHAS:-}$1; "; }
TTY=/dev/tty

passo "1/8 Conferindo a máquina"
echo "usuário: $(whoami)  arquitetura: $(uname -m)  sistema: $(. /etc/os-release; echo "$PRETTY_NAME")"

passo "2/8 Programas do sistema (git, ffmpeg, python)"
sudo apt-get update -qq
sudo DEBIAN_FRONTEND=noninteractive apt-get install -y -qq git curl cron ffmpeg python3-venv python3-pip python3-numpy python3-scipy ca-certificates >/dev/null || falhou "apt"
ffmpeg -version | head -1

passo "3/8 Node.js"
if ! command -v node >/dev/null || [ "$(node -v | sed 's/v//;s/\..*//')" -lt 18 ]; then
  curl -fsSL https://deb.nodesource.com/setup_20.x | sudo -E bash - >/dev/null && sudo apt-get install -y -qq nodejs >/dev/null || falhou "node"
fi
echo "node $(node -v)  npm $(npm -v)"

passo "4/8 Ambiente Python (vozes gratuitas)"
[ -x "$VENV/bin/python3" ] || python3 -m venv --system-site-packages "$VENV"
"$VENV/bin/pip" install -q --upgrade pip >/dev/null
"$VENV/bin/pip" install -q piper-tts edge-tts || falhou "pip vozes"
"$VENV/bin/python3" -c "import numpy, scipy; print('numpy', numpy.__version__, 'scipy', scipy.__version__)"

passo "5/8 Acesso ao repositório privado no GitHub"
KEY="$HOME/.ssh/palavra_github"; mkdir -p "$HOME/.ssh"; chmod 700 "$HOME/.ssh"
[ -f "$KEY" ] || ssh-keygen -t ed25519 -N "" -C "servidor-palavra-animada" -f "$KEY" >/dev/null
if ! grep -q "Host github-palavra" "$HOME/.ssh/config" 2>/dev/null; then
  printf '\nHost github-palavra\n  HostName github.com\n  User git\n  IdentityFile %s\n  IdentitiesOnly yes\n  StrictHostKeyChecking accept-new\n' "$KEY" >> "$HOME/.ssh/config"
  chmod 600 "$HOME/.ssh/config"
fi
conectado() { ssh -o BatchMode=yes -T github-palavra 2>&1 | grep -q "successfully authenticated"; }
if ! conectado; then
  echo
  echo "Falta autorizar este servidor no GitHub. Faça assim:"
  echo "  1. Abra: https://github.com/om4ths/biblia-videos/settings/keys/new"
  echo "  2. Title: servidor-oracle"
  echo "  3. Key: copie e cole a linha abaixo inteira"
  echo
  cat "$KEY.pub"
  echo
  echo "  4. Marque 'Allow write access' (o servidor envia os testes e os vídeos prontos)"
  echo "  5. Clique em 'Add key'"
  for i in 1 2 3 4 5; do
    read -r -p "Quando terminar, aperte Enter aqui... " _ < "$TTY"
    if conectado; then break; fi
    echo "Ainda não funcionou. Confira se colou a linha inteira e tente de novo."
  done
fi
conectado && echo "GitHub: conectado" || { falhou "github"; echo "Sem acesso ao GitHub, não dá para continuar."; exit 1; }

passo "6/8 Baixando o projeto"
if [ -d "$REPO/.git" ]; then git -C "$REPO" config remote.origin.fetch "+refs/heads/main:refs/remotes/origin/main"; git -C "$REPO" pull -q --ff-only || falhou "git pull"
else git clone -q --single-branch -b main github-palavra:om4ths/biblia-videos.git "$REPO" || falhou "git clone"; fi
git -C "$REPO" config remote.origin.fetch "+refs/heads/main:refs/remotes/origin/main"   # só o ramo principal (o ramo "modelos" é grande)
git -C "$REPO" config user.name "Servidor Palavra Animada"
git -C "$REPO" config user.email "servidor@palavra-animada.local"
cd "$REPO/motor" && npm ci --silent >/dev/null 2>&1 || npm install --silent >/dev/null || falhou "npm"
sudo npx --yes playwright install-deps chromium >/dev/null 2>&1 || falhou "dependências do chromium"
npx --yes playwright install chromium >/dev/null 2>&1 || falhou "chromium"
echo "projeto em $REPO"

passo "7/8 Testes: vozes gratuitas e uma prévia do Salmo 23"
mkdir -p "$REPO/testes"
bash "$REPO/motor/vozes/testar_vozes.sh" || falhou "teste de vozes"
T0=$(date +%s)
if python3 produzir.py ../episodios/salmo-023 --previa 8,20,36,50 > "$BASE/teste-render.log" 2>&1; then
  cp ../episodios/salmo-023/saida/previa.jpg "$REPO/testes/previa-servidor.jpg"; echo "prévia OK em $(( $(date +%s) - T0 )) s"
else falhou "render"; tail -20 "$BASE/teste-render.log"; fi
REND=$(( $(date +%s) - T0 ))

passo "8/8 Atualização automática e relatório"
LINHA="*/15 * * * * cd $REPO && git pull -q --ff-only >> $BASE/atualizacao.log 2>&1"
( crontab -l 2>/dev/null | grep -v "biblia-videos && git pull"; echo "$LINHA" ) | crontab -
{
  echo "Relatório da instalação - $(date '+%d/%m/%Y %H:%M')"
  echo "arquitetura: $(uname -m) | $(. /etc/os-release; echo "$PRETTY_NAME") | CPUs: $(nproc) | memória: $(free -g | awk '/Mem/{print $2}') GB"
  echo "node $(node -v) | $(python3 --version) | $(ffmpeg -version | head -1 | cut -d' ' -f1-3)"
  echo "prévia do Salmo 23 (4 imagens): ${REND} s"
  echo "vozes:"; cat "$REPO/testes/vozes/resultado.txt" 2>/dev/null
  echo "falhas: ${FALHAS:-nenhuma}"
} > "$REPO/testes/relatorio-instalacao.txt"
cat "$REPO/testes/relatorio-instalacao.txt"
cd "$REPO" && git add testes && git commit -qm "Servidor: relatório da instalação, vozes de teste e prévia" && git push -q && echo "Relatório enviado ao GitHub."

echo
echo "================ Instalação concluída."
echo "Avise o Claude no chat: ele lê o relatório e as vozes direto do GitHub."

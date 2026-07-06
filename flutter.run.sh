#!/bin/bash
# Uso: ./rodar.sh <n>
# Abre n instâncias do app Flutter no Linux desktop, com intervalo de 3s
# entre cada uma para evitar a corrida no carregamento de fontes.

N=${1:-2}

if ! [[ "$N" =~ ^[1-9][0-9]*$ ]]; then
  echo "Uso: $0 <numero_de_instancias>"
  echo "Exemplo: $0 3"
  exit 1
fi

FRONTEND_DIR="$(dirname "$0")/frontend"

if [ ! -d "$FRONTEND_DIR" ]; then
  echo "Pasta frontend não encontrada em: $FRONTEND_DIR"
  exit 1
fi

echo "Abrindo $N instância(s) do app..."

for i in $(seq 1 "$N"); do
  echo "  Instância $i/$N..."
  (cd "$FRONTEND_DIR" && flutter run -d linux) &
  if [ "$i" -lt "$N" ]; then
    sleep 3
  fi
done

echo "Todas as $N instâncias iniciadas. Ctrl+C neste terminal não fecha os apps."
wait

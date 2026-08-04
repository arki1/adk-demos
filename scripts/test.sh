#!/usr/bin/env bash
#

BASEDIR="$(dirname $0)/../agents"
BASEDIR="$(readlink -f $BASEDIR)"
cd $BASEDIR

PROMPT="Vamos criar um produto para o dia dos pais. O tema é um porta-lápis e porta-celular em formato de caixa de ferramentas na cor vemelha, sem personalização. Pode seguir sem aprovação adicional: estas configurações estão aprovadas.\nAprovado!"

echo -e "$PROMPT" | adk run --no_use_local_storage ./product_designer/

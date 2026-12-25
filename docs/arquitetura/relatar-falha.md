# Relatar falha: relatório local, sem envio automático

O Lumiere não tem servidor de relatos nem envia relatórios pela rede. A pessoa monta o
relatório no app, revê todo o conteúdo e decide se o copia ou guarda como arquivo para
partilhar onde quiser (por exemplo, numa issue que ela própria abra).

## O que está pronto no app

A parte portátil fica em `Sources/LumiereRuntime/FailureReporting/`:

- o registro local começa **desligado** e só grava depois de aceite explícito;
- no Mac, a pasta é `~/Library/Logs/Lumiere/`;
- há no máximo três arquivos de 512 KB, com rotação; desligar a opção apaga esses arquivos;
- cada registro tem data, versão, área, código e mensagem curta, já sem dados pessoais;
- o pacote junta versão do app e do sistema, idioma, modelo do Mac (nunca número de série), últimos erros, comentário opcional limpo e anexo de log limitado;
- `PreparedFailureReport.preview()` mostra exatamente os bytes JSON que serão copiados ou guardados, com limite de 256 KB;
- não há código de envio, endereço configurável nem token no app: os botões são apenas **Copiar relatório** e **Salvar como arquivo…**.

## Fluxo

1. A pessoa aceita guardar erros localmente ou mantém a opção desligada.
2. Em **Relatar falha…**, o app monta o pacote e mostra todo o conteúdo.
3. A pessoa copia o relatório ou guarda o arquivo JSON.
4. Se quiser, partilha esse conteúdo manualmente — nada sai do computador sem essa ação.

Formato do arquivo: o JSON de `FailureReportPackage`, esquema versão 1.

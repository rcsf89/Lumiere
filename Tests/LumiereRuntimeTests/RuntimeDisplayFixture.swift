import LumiereCore

/// Independent expected Windows presentation strings copied from the reviewed translation draft.
/// The tests read the selected language once per comparison; they neither mutate shared defaults
/// nor derive expected strings by calling the production localizer. Mac keeps its legacy assertions.
enum RuntimeDisplayFixture {
    case absenceFragment, accountEmail, accountRejected, claudeMissing, connected, connectedAccount, decision, decisionHelp, declined, escapeHint, escapeStop, invalidAddress, keySaved, lastTestFailed, local401, local402, local403, local404, local408, local422, local503, localBadBody, localDecode, localEmpty, localIneligible, localMissing, localNetwork, localSupported, localTimeout, lostListening, modelsBadBody, modelsEmpty, modelsError, modelsIneligible, newItemMissing, noBalance, noVoice, paidEndpoint, planNotEligible, plannerNoAction, rateLimit, realCall, rejectedKey, rejectedTest, rejectedTestTooltip, retryFragment, retrying, screenNotVerified, scroll, serverError, serverUnreachable, shortcutStop, signIn, signInAgain, signInToUse, text, timeout, usageLimit, voice, voiceStop, writing

    private var values: [String] {
        switch self {
        case .absenceFragment:
            ["não anunciou",
             "did not advertise",
             "no ha anunciado",
             "sans indiquer",
             "nicht gemeldet",
             "提示しませんでした",
             "未列出"]
        case .accountEmail:
            ["Sessão iniciada como \\($0)",
             "Connected as \\($0)",
             "Conectado como \\($0)",
             "Connecté en tant que \\($0)",
             "Verbunden als \\($0)",
             "\\($0) として接続済み",
             "已以 \\($0) 身份连接"]
        case .accountRejected:
            ["O ChatGPT recusou o pedido. Confirma o modelo, o teu plano e a região.",
             "ChatGPT rejected the request. Check the model, your plan, and your region.",
             "ChatGPT ha rechazado la solicitud. Comprueba el modelo, tu plan y la región.",
             "ChatGPT a refusé la demande. Vérifiez le modèle, votre abonnement et votre région.",
             "ChatGPT hat die Anfrage abgelehnt. Prüfe das Modell, deinen Tarif und deine Region.",
             "ChatGPT がリクエストを拒否しました。モデル、プラン、地域を確認してください。",
             "ChatGPT 拒绝了请求。请检查模型、套餐和地区。"]
        case .claudeMissing:
            ["O Claude Code não está instalado. Consulta as instruções oficiais em claude.com/claude-code antes de o instalares; tenta depois novamente.",
             "Claude Code is not installed. Check the official instructions at claude.com/claude-code before installing it, then try again.",
             "Claude Code no está instalado. Consulta las instrucciones oficiales en claude.com/claude-code antes de instalarlo y después vuelve a intentarlo.",
             "Claude Code n’est pas installé. Consultez les instructions officielles sur claude.com/claude-code avant de l’installer, puis réessayez.",
             "Claude Code ist nicht installiert. Lies vor der Installation die offizielle Anleitung unter claude.com/claude-code und versuche es danach erneut.",
             "Claude Code がインストールされていません。インストールの前に claude.com/claude-code の公式手順を確認し、インストール後にもう一度お試しください。",
             "未安装 Claude Code。请先参阅 claude.com/claude-code 上的官方安装说明，安装后再试。"]
        case .connected:
            ["Ligação estabelecida. O servidor respondeu.",
             "Connection working. The server responded.",
             "La conexión funciona. El servidor ha respondido.",
             "La connexion fonctionne. Le serveur a répondu.",
             "Verbindung erfolgreich. Der Server hat geantwortet.",
             "接続できました。サーバーが応答しました。",
             "连接正常。服务器已响应。"]
        case .connectedAccount:
            ["Sessão iniciada no ChatGPT",
             "Connected to ChatGPT",
             "Conectado a ChatGPT",
             "Connecté à ChatGPT",
             "Mit ChatGPT verbunden",
             "ChatGPT に接続済み",
             "已连接到 ChatGPT"]
        case .decision:
            ["Decisão",
             "Decision",
             "Decisión",
             "Décision",
             "Entscheidung",
             "判断",
             "决策"]
        case .decisionHelp:
            ["Permite à aplicação interpretar o pedido, observar o ecrã e decidir o próximo passo.",
             "It's what makes the app work: it understands the request, looks at the screen, and decides the next step.",
             "Permite que la aplicación entienda la solicitud, observe la pantalla y decida el siguiente paso.",
             "Ce composant permet à l’application de fonctionner : il comprend la demande, observe l’écran et détermine l’étape suivante.",
             "Damit die App funktioniert, versteht sie deine Anfrage, betrachtet den Bildschirm und entscheidet über den nächsten Schritt.",
             "リクエストを理解し、画面を確認して、次の操作を判断する機能です。",
             "负责理解请求、查看屏幕并决定下一步，是应用工作的核心。"]
        case .declined:
            ["Ok, não fiz isso.",
             "OK, I didn't do that.",
             "De acuerdo, no lo he hecho.",
             "D’accord, je n’ai pas effectué cette action.",
             "Okay, ich habe die Aktion nicht ausgeführt.",
             "わかりました。その操作は行っていません。",
             "好的，未执行该操作。"]
        case .escapeHint:
            ["Carrega novamente em Esc para parar",
             "Press Esc again to stop",
             "Vuelve a pulsar Esc para detenerlo",
             "Appuyez à nouveau sur Échap pour arrêter",
             "Drücke erneut Esc, um zu stoppen",
             "停止するには Esc キーをもう一度押してください",
             "再按一次 Esc 即可停止"]
        case .escapeStop:
            ["Interrompido (Esc×2)",
             "Interrupted (Esc×2)",
             "Interrumpido (Esc×2)",
             "Interrompu (Échap × 2)",
             "Unterbrochen (Esc×2)",
             "中断しました（Esc×2）",
             "已中断（Esc×2）"]
        case .invalidAddress:
            ["Endereço do fornecedor inválido. Confirma o endereço introduzido. Não foi enviado nenhum pedido.",
             "Invalid provider address. Check the address you entered. No call was sent.",
             "La dirección del proveedor no es válida. Comprueba la dirección que has introducido. No se ha enviado ninguna llamada.",
             "Adresse du fournisseur non valide. Vérifiez l’adresse saisie. Aucun appel n’a été effectué.",
             "Ungültige Anbieteradresse. Prüfe die eingegebene Adresse. Es wurde keine Anfrage gesendet.",
             "プロバイダーのアドレスが無効です。入力したアドレスを確認してください。呼び出しは送信していません。",
             "服务提供商地址无效。请检查输入的地址。未发起调用。"]
        case .keySaved:
            ["Chave guardada",
             "Key saved",
             "Clave guardada",
             "Clé enregistrée",
             "Schlüssel gespeichert",
             "キーを保存済み",
             "密钥已保存"]
        case .lastTestFailed:
            ["Falhou no último teste",
             "Failed the last test",
             "La última prueba ha fallado",
             "Échec du dernier test",
             "Letzter Test fehlgeschlagen",
             "前回のテストに失敗",
             "上次测试未通过"]
        case .local401:
            ["O servidor local devolveu 401 (autenticação exigida ou recusada). O modo local não envia chaves.",
             "The local server returned 401 (authentication required or refused). Local mode does not send keys.",
             "El servidor local ha devuelto 401 (se requiere autenticación o se ha rechazado). El modo local no envía claves.",
             "Le serveur local a renvoyé le code 401 (authentification requise ou refusée). Le mode local n’envoie pas de clé.",
             "Der lokale Server hat 401 zurückgegeben (Authentifizierung erforderlich oder abgelehnt). Der lokale Modus sendet keine Schlüssel.",
             "ローカルサーバーが 401 を返しました（認証が必要か、認証が拒否されました）。ローカルモードではキーを送信しません。",
             "本地服务器返回 401（需要身份验证，或身份验证被拒绝）。本地模式不会发送密钥。"]
        case .local402:
            ["O servidor local recusou o pedido (402). Confirma que está a servir modelos instalados localmente.",
             "The local server rejected the request (402). Check that it is serving locally installed models.",
             "El servidor local ha rechazado la solicitud (402). Comprueba que ofrezca modelos instalados localmente.",
             "Le serveur local a refusé la demande (402). Vérifiez qu’il fournit des modèles installés localement.",
             "Der lokale Server hat die Anfrage abgelehnt (402). Prüfe, ob er lokal installierte Modelle bereitstellt.",
             "ローカルサーバーがリクエストを拒否しました（402）。ローカルにインストールしたモデルを提供していることを確認してください。",
             "本地服务器拒绝了请求 (402)。请确认它提供的是本机已安装的模型。"]
        case .local403:
            ["O servidor local não autorizou o pedido (403). Confirma a configuração de acesso local. O modo local não envia chaves.",
             "The local server did not authorize the request (403). Check your local access settings. Local mode does not send keys.",
             "El servidor local no ha autorizado la solicitud (403). Comprueba los ajustes de acceso local. El modo local no envía claves.",
             "Le serveur local n’a pas autorisé la demande (403). Vérifiez les paramètres d’accès local. Le mode local n’envoie pas de clé.",
             "Der lokale Server hat die Anfrage nicht genehmigt (403). Prüfe die lokale Zugriffskonfiguration. Der lokale Modus sendet keine Schlüssel.",
             "ローカルサーバーがリクエストを許可しませんでした（403）。ローカルアクセスの設定を確認してください。ローカルモードではキーを送信しません。",
             "本地服务器拒绝了请求 (403)。请检查本地访问配置。本地模式不会发送密钥。"]
        case .local404:
            ["O servidor local não encontrou este endereço (\\(status)). Confirma o endereço da API no Ollama ou no LM Studio.",
             "The local server could not find this address (\\(status)). Check the API address in Ollama or LM Studio.",
             "El servidor local no ha encontrado esta dirección (\\(status)). Comprueba la dirección de la API en Ollama o LM Studio.",
             "Le serveur local n’a pas trouvé cette adresse (\\(status)). Vérifiez l’adresse de l’API dans Ollama ou LM Studio.",
             "Der lokale Server konnte die Adresse nicht finden (\\(status)). Prüfe die API-Adresse in Ollama oder LM Studio.",
             "ローカルサーバーでこのアドレスが見つかりませんでした（\\(status)）。Ollama または LM Studio の API アドレスを確認してください。",
             "本地服务器找不到此地址 (\\(status))。请检查 Ollama 或 LM Studio 中的 API 地址。"]
        case .local408:
            ["O servidor local devolveu um erro de tempo limite (408). Não foi possível verificar o modelo.",
             "The local server returned a timeout error (408). The model could not be verified.",
             "El servidor local ha devuelto un error de tiempo de espera (408). No se ha podido verificar el modelo.",
             "Le serveur local a signalé un dépassement de délai (408). Impossible de vérifier le modèle.",
             "Der lokale Server hat eine Zeitüberschreitung gemeldet (408). Das Modell konnte nicht verifiziert werden.",
             "ローカルサーバーでタイムアウトしました（408）。モデルを確認できませんでした。",
             "本地服务器返回超时错误 (408)。无法验证模型。"]
        case .local422:
            ["O servidor local recusou o pedido (\\(status)). Confirma a configuração do modelo.",
             "The local server rejected the request (\\(status)). Check the model configuration.",
             "El servidor local ha rechazado la solicitud (\\(status)). Comprueba la configuración del modelo.",
             "Le serveur local a refusé la demande (\\(status)). Vérifiez la configuration du modèle.",
             "Der lokale Server hat die Anfrage abgelehnt (\\(status)). Prüfe die Modellkonfiguration.",
             "ローカルサーバーがリクエストを拒否しました（\\(status)）。モデルの設定を確認してください。",
             "本地服务器拒绝了请求 (\\(status))。请检查模型配置。"]
        case .local503:
            ["O servidor local respondeu, mas está temporariamente indisponível (503). Tenta novamente mais tarde.",
             "The local server responded but is temporarily unavailable (503). Try again later.",
             "El servidor local ha respondido, pero no está disponible temporalmente (503). Vuelve a intentarlo más tarde.",
             "Le serveur local a répondu, mais il est temporairement indisponible (503). Réessayez plus tard.",
             "Der lokale Server hat geantwortet, ist aber vorübergehend nicht verfügbar (503). Versuche es später erneut.",
             "ローカルサーバーは応答しましたが、一時的に利用できません（503）。しばらくしてからお試しください。",
             "本地服务器已响应，但暂时不可用 (503)。请稍后重试。"]
        case .localBadBody:
            ["O endereço local respondeu, mas não devolveu uma lista de modelos reconhecível. Confirma o endereço da API. Não foi possível verificar o modelo.",
             "The local address responded but did not return a recognizable model list. Check the API address. The model could not be verified.",
             "La dirección local ha respondido, pero no ha devuelto una lista de modelos reconocible. Comprueba la dirección de la API. No se ha podido verificar el modelo.",
             "L’adresse locale a répondu sans fournir de liste de modèles reconnue. Vérifiez l’adresse de l’API. Impossible de vérifier le modèle.",
             "Die lokale Adresse hat geantwortet, aber keine erkennbare Modellliste zurückgegeben. Prüfe die API-Adresse. Das Modell konnte nicht verifiziert werden.",
             "ローカルの接続先から応答はありましたが、モデル一覧を認識できませんでした。API アドレスを確認してください。モデルは未確認です。",
             "本地地址已响应，但未返回可识别的模型列表。请检查 API 地址。无法验证模型。"]
        case .localDecode:
            ["O endereço local não devolveu uma lista de modelos reconhecível. Não foi possível verificar o modelo.",
             "The local address did not return a recognizable model list. The model could not be verified.",
             "La dirección local no ha devuelto una lista de modelos reconocible. No se ha podido verificar el modelo.",
             "L’adresse locale n’a pas renvoyé de liste de modèles reconnue. Impossible de vérifier le modèle.",
             "Die lokale Adresse hat keine erkennbare Modellliste zurückgegeben. Das Modell konnte nicht verifiziert werden.",
             "ローカルの接続先から認識可能なモデル一覧が返されませんでした。モデルを確認できませんでした。",
             "本地地址未返回可识别的模型列表。无法验证模型。"]
        case .localEmpty:
            ["O servidor local respondeu, mas não anunciou nenhum modelo disponível. Confirma se tem modelos disponíveis no Ollama ou no LM Studio. Não foi enviado nenhum pedido de geração.",
             "The local server responded but listed no available models. Check that models are available in Ollama or LM Studio. No generation request was sent.",
             "El servidor local ha respondido, pero no ha anunciado ningún modelo disponible. Comprueba si hay modelos disponibles en Ollama o LM Studio. No se ha enviado ninguna solicitud de generación.",
             "Le serveur local a répondu sans indiquer de modèle disponible. Vérifiez la disponibilité des modèles dans Ollama ou LM Studio. Aucune demande de génération n’a été envoyée.",
             "Der lokale Server hat geantwortet, aber keine verfügbaren Modelle gemeldet. Prüfe die verfügbaren Modelle in Ollama oder LM Studio. Es wurde keine Generierungsanfrage gesendet.",
             "ローカルサーバーは応答しましたが、利用可能なモデルを提示しませんでした。Ollama または LM Studio のモデルを確認してください。生成リクエストは送信していません。",
             "本地服务器已响应，但没有列出可用模型。请检查 Ollama 或 LM Studio 中是否有可用模型。未发送任何生成请求。"]
        case .localIneligible:
            ["O servidor anunciou o modelo escolhido, mas o catálogo não o confirma como utilizável para conversa local. Escolhe um modelo de texto local. Não foi enviado nenhum pedido de geração.",
             "The server advertised the selected model, but the catalog does not establish that it is suitable for local chat. Choose a local text model. No inference request was sent.",
             "El servidor ha anunciado el modelo seleccionado, pero el catálogo no confirma que sea apto para conversar en local. Elige un modelo de texto local. No se ha enviado ninguna solicitud de generación.",
             "Le serveur propose le modèle sélectionné, mais le catalogue ne confirme pas sa compatibilité avec la conversation locale. Choisissez un modèle de texte local. Aucune demande de génération n’a été envoyée.",
             "Der Server hat das gewählte Modell gemeldet, aber seine Eignung für lokale Chats geht nicht aus dem Katalog hervor. Wähle ein lokales Textmodell. Es wurde keine Generierungsanfrage gesendet.",
             "選択したモデルは一覧にありますが、ローカルの会話に使えることをカタログから確認できません。ローカルのテキストモデルを選んでください。生成リクエストは送信していません。",
             "服务器已列出所选模型，但目录未确认该模型适合本地对话。请选择本地文本模型。未发送生成请求。"]
        case .localMissing:
            ["O servidor local respondeu, mas não anunciou o modelo escolhido. Confirma o nome, a versão e se está disponível no servidor. Não foi enviado nenhum pedido de geração.",
             "The local server responded but did not advertise the selected model. Check its name, tag and server availability. No inference request was sent.",
             "El servidor local ha respondido, pero no ha anunciado el modelo seleccionado. Comprueba el nombre, la versión y su disponibilidad en el servidor. No se ha enviado ninguna solicitud de generación.",
             "Le serveur local a répondu sans indiquer le modèle sélectionné. Vérifiez son nom, sa version et sa disponibilité sur le serveur. Aucune demande de génération n’a été envoyée.",
             "Der lokale Server hat geantwortet, aber das ausgewählte Modell nicht gemeldet. Prüfe den Namen, die Version und die Verfügbarkeit auf dem Server. Es wurde keine Generierungsanfrage gesendet.",
             "ローカルサーバーの一覧に選択したモデルがありません。モデル名、タグ、サーバーで利用可能かどうかを確認してください。生成リクエストは送信していません。",
             "本地服务器已响应，但未列出所选模型。请检查模型名称、版本以及它在服务器上是否可用。未发送生成请求。"]
        case .localNetwork:
            ["Não foi possível contactar o servidor local. Confirma que o Ollama ou o LM Studio está a correr e que o endereço está correto. Este teste dirige-se ao endereço local configurado.",
             "Could not reach the local server. Check that Ollama or LM Studio is running and that the address is correct. This test targets the configured local address.",
             "No se ha podido contactar con el servidor local. Comprueba que Ollama o LM Studio esté en ejecución y que la dirección sea correcta. Esta prueba se dirige a la dirección local configurada.",
             "Impossible de joindre le serveur local. Vérifiez qu’Ollama ou LM Studio est en cours d’exécution et que l’adresse est correcte. Ce test utilise l’adresse locale configurée.",
             "Der lokale Server war nicht erreichbar. Prüfe, ob Ollama oder LM Studio läuft und die Adresse stimmt. Dieser Test verwendet die eingerichtete lokale Adresse.",
             "ローカルサーバーに接続できませんでした。Ollama または LM Studio が実行中で、アドレスが正しいことを確認してください。このテストの送信先は設定済みのローカルアドレスです。",
             "无法连接到本地服务器。请确认 Ollama 或 LM Studio 正在运行，且地址正确。此测试仅访问配置的本地地址。"]
        case .localSupported:
            ["O servidor local anunciou o modelo escolhido. Foi consultada apenas a lista: esta verificação não confirma geração de texto, visão ou funcionamento offline.",
             "The local server advertised the selected model. Only the list was checked: this does not verify text generation, vision or offline operation.",
             "El servidor local ha anunciado el modelo seleccionado. Solo se ha consultado la lista: esta comprobación no valida la generación de texto, la visión ni el funcionamiento sin conexión.",
             "Le serveur local propose le modèle sélectionné. Seule la liste a été consultée : cette vérification ne confirme ni la génération de texte, ni la vision, ni le fonctionnement hors ligne.",
             "Der lokale Server hat das gewählte Modell gemeldet. Es wurde nur die Liste geprüft, nicht die Textgenerierung, die Bildverarbeitung oder der Offlinebetrieb.",
             "選択したモデルがローカルサーバーの一覧にありました。一覧を確認しただけで、テキスト生成、画像認識、オフライン動作は確認していません。",
             "本地服务器已列出所选模型。仅检查了列表，未验证文本生成、视觉或离线运行能力。"]
        case .localTimeout:
            ["O servidor local demorou demasiado a responder. Confirma se está a correr e tenta novamente.",
             "The local server took too long to respond. Check that it is running and try again.",
             "El servidor local ha tardado demasiado en responder. Comprueba que esté en ejecución y vuelve a intentarlo.",
             "Le serveur local a mis trop de temps à répondre. Vérifiez qu’il fonctionne et réessayez.",
             "Der lokale Server hat nicht rechtzeitig geantwortet. Prüfe, ob er läuft, und versuche es erneut.",
             "ローカルサーバーが時間内に応答しませんでした。起動していることを確認し、もう一度お試しください。",
             "本地服务器响应超时。请确认它正在运行，然后重试。"]
        case .lostListening:
            ["Parei de deslocar a página porque deixei de te ouvir.",
             "I stopped scrolling because I could no longer hear you.",
             "He dejado de desplazar la página porque ya no te oía.",
             "J’ai arrêté le défilement, car je ne vous entendais plus.",
             "Ich habe das Scrollen beendet, weil ich dich nicht mehr hören konnte.",
             "音声が聞こえなくなったため、スクロールを停止しました。",
             "已停止滚动页面，因为听不到你的声音了。"]
        case .modelsBadBody:
            ["O endereço respondeu, mas não parece ser uma API de modelos (devolveu uma página ou texto). Confirma o endereço do fornecedor ou introduz o nome do modelo.",
             "The address responded, but it doesn't look like a model API (it returned a page or text). Check the provider address or enter the model name.",
             "La dirección ha respondido, pero no parece ser una API de modelos (ha devuelto una página o texto). Comprueba la dirección del proveedor o introduce el nombre del modelo.",
             "L’adresse a répondu, mais ne semble pas correspondre à une API de modèles (une page ou du texte a été renvoyé). Vérifiez l’adresse du fournisseur ou saisissez le nom du modèle.",
             "Die Adresse hat geantwortet, scheint aber keine Modell-API zu sein (eine Seite oder Text wurde zurückgegeben). Prüfe die Anbieteradresse oder gib den Modellnamen ein.",
             "接続先はページまたはテキストを返しました。モデル API ではないようです。プロバイダーのアドレスを確認するか、モデル名を入力してください。",
             "该地址已响应，但返回的是网页或文本，不像模型 API。请检查服务提供商地址，或手动输入模型名称。"]
        case .modelsEmpty:
            ["O fornecedor respondeu, mas não indicou modelos para esta chave. Introduz o nome do modelo.",
             "The provider responded but listed no models for this key. Enter the model name.",
             "El proveedor ha respondido, pero no ha indicado ningún modelo para esta clave. Introduce el nombre del modelo.",
             "Le fournisseur a répondu sans proposer de modèle pour cette clé. Saisissez le nom du modèle.",
             "Der Anbieter hat geantwortet, aber für diesen Schlüssel keine Modelle aufgelistet. Gib den Modellnamen ein.",
             "プロバイダーは応答しましたが、このキーで使用できるモデルは表示されませんでした。モデル名を入力してください。",
             "服务提供商已响应，但没有为此密钥列出任何模型。请手动输入模型名称。"]
        case .modelsError:
            ["O fornecedor devolveu um erro em vez da lista de modelos. Introduz o nome do modelo.",
             "The provider responded with an error instead of the model list. Enter the model name.",
             "El proveedor ha devuelto un error en lugar de la lista de modelos. Introduce el nombre del modelo.",
             "Le fournisseur a renvoyé une erreur à la place de la liste de modèles. Saisissez le nom du modèle.",
             "Der Anbieter hat statt der Modellliste einen Fehler zurückgegeben. Gib den Modellnamen ein.",
             "プロバイダーがモデル一覧の代わりにエラーを返しました。モデル名を入力してください。",
             "服务提供商返回了错误，而不是模型列表。请手动输入模型名称。"]
        case .modelsIneligible:
            ["A lista deste fornecedor não tem modelos compatíveis. Introduz o nome do modelo.",
             "This provider's list has no models that work here. Enter the model name.",
             "La lista del proveedor no incluye ningún modelo compatible. Introduce el nombre del modelo.",
             "Ce fournisseur ne répertorie aucun modèle compatible ici. Saisissez le nom du modèle.",
             "Die Liste dieses Anbieters enthält keine geeigneten Modelle. Gib den Modellnamen ein.",
             "このプロバイダーの一覧に対応モデルがありません。モデル名を入力してください。",
             "此服务提供商的列表中没有适用的模型。请手动输入模型名称。"]
        case .newItemMissing:
            ["Não consegui criar o novo item, por isso não escrevi no que já estava aberto.",
             "I couldn't create the new item, so I didn't enter text in the item that was already open.",
             "No he podido crear el elemento nuevo, así que no he escrito en el que ya estaba abierto.",
             "Je n’ai pas pu créer le nouvel élément. Je n’ai donc rien écrit dans celui qui était déjà ouvert.",
             "Ich konnte das neue Element nicht erstellen. Deshalb habe ich nichts in das bereits geöffnete Element geschrieben.",
             "新しい項目を作成できなかったため、すでに開いていた項目には何も入力していません。",
             "无法创建新项目，因此没有向已打开的项目写入内容。"]
        case .noBalance:
            ["Esta chave não tem saldo (402). Adiciona crédito junto do fornecedor e tenta novamente.",
             "No balance for this key (402). Add credit with the provider and try again.",
             "Esta clave no tiene saldo (402). Añade crédito en el proveedor y vuelve a intentarlo.",
             "Crédit insuffisant pour cette clé (402). Ajoutez du crédit chez le fournisseur et réessayez.",
             "Kein Guthaben für diesen Schlüssel (402). Lade beim Anbieter Guthaben auf und versuche es erneut.",
             "このキーの残高がありません（402）。プロバイダーで残高を追加して、もう一度お試しください。",
             "此密钥的余额不足 (402)。请在服务提供商处充值后重试。"]
        case .noVoice:
            ["A entrada de voz não está disponível. Podes escrever o teu pedido.",
             "Voice input is unavailable. You can type your request.",
             "La entrada de voz no está disponible. Puedes escribir tu solicitud.",
             "La saisie vocale est indisponible. Vous pouvez saisir votre demande au clavier.",
             "Die Spracheingabe ist nicht verfügbar. Du kannst deine Anfrage eintippen.",
             "音声入力は利用できません。リクエストはテキストで入力できます。",
             "语音输入不可用。可以改用键盘输入请求。"]
        case .paidEndpoint:
            ["Este fornecedor não tem um teste gratuito: testar a chave exige uma chamada de decisão paga. Nada foi enviado. Se quiseres, seleciona «\\(Self.realCallActionTitlePtBR())».",
             "This provider has no free test: testing the key takes a paid decision call. Nothing was sent. If you want, use “\\(Self.realCallActionTitlePtBR())”.",
             "Este proveedor no ofrece pruebas gratuitas: para probar la clave hay que hacer una llamada de decisión de pago. No se ha enviado nada. Si quieres, usa «\\(Self.realCallActionTitlePtBR())».",
             "Ce fournisseur ne propose pas de test gratuit : tester la clé nécessite un appel de décision payant. Rien n’a été envoyé. Si vous le souhaitez, utilisez « \\(Self.realCallActionTitlePtBR()) ».",
             "Dieser Anbieter bietet keinen kostenlosen Test an. Das Testen des Schlüssels erfordert eine kostenpflichtige Entscheidungsanfrage. Es wurde nichts gesendet. Du kannst „\\(Self.realCallActionTitlePtBR())“ wählen.",
             "このプロバイダーには無料テストがありません。キーのテストには有料の判断呼び出しが必要です。何も送信していません。希望する場合は「\\(Self.realCallActionTitlePtBR())」を選んでください。",
             "此服务提供商不支持免费测试。验证密钥需进行一次付费决策调用。未发送任何内容。如有需要，请选择“\\(Self.realCallActionTitlePtBR())”。"]
        case .planNotEligible:
            ["O ChatGPT não permite usar o plano nesta conta. Verifica o teu plano, o espaço de trabalho e a região, ou usa uma chave de API.",
             "ChatGPT doesn't allow plan use for this account. Check your plan, workspace, and region, or use an API key.",
             "ChatGPT no permite usar el plan con esta cuenta. Comprueba tu plan, el espacio de trabajo y la región, o usa una clave de la API.",
             "ChatGPT n’autorise pas l’utilisation de l’abonnement pour ce compte. Vérifiez votre abonnement, votre espace de travail et votre région, ou utilisez une clé API.",
             "ChatGPT erlaubt diesem Konto nicht, den Tarif zu verwenden. Prüfe deinen Tarif, deinen Arbeitsbereich und deine Region oder verwende einen API-Schlüssel.",
             "このアカウントでは ChatGPT プランを使用できません。プラン、ワークスペース、地域を確認するか、API キーを使用してください。",
             "此账号无法通过 ChatGPT 套餐使用该服务。请检查套餐、工作区和地区，或使用 API 密钥。"]
        case .plannerNoAction:
            ["O modelo de texto não indicou nenhuma ação que eu possa executar. Tenta novamente ou escolhe outro modelo em Definições › Fornecedores.",
             "The text model did not suggest an action I can perform. Try again or choose another model in Settings › Providers.",
             "El modelo de texto no ha indicado ninguna acción que pueda ejecutar. Vuelve a intentarlo o elige otro modelo en Ajustes › Proveedores.",
             "Le modèle de texte n’a proposé aucune action que je puisse exécuter. Réessayez ou choisissez un autre modèle dans Paramètres › Fournisseurs.",
             "Das Textmodell hat keine ausführbare Aktion angegeben. Versuche es erneut oder wähle unter Einstellungen › Anbieter ein anderes Modell.",
             "テキストモデルから実行可能な操作が返されませんでした。もう一度試すか、「設定」›「プロバイダー」で別のモデルを選んでください。",
             "文本模型未给出可执行的操作。请重试，或在“设置 › 服务提供商”中选择其他模型。"]
        case .rateLimit:
            ["O fornecedor pediu para esperar (429). Tenta novamente daqui a pouco.",
             "The provider asked to wait (429). Try again in a moment.",
             "El proveedor ha pedido que esperes (429). Vuelve a intentarlo en unos instantes.",
             "Le fournisseur vous demande de patienter (429). Réessayez dans quelques instants.",
             "Der Anbieter bittet darum, zu warten (429). Versuche es gleich noch einmal.",
             "プロバイダーから待機するよう求められました（429）。しばらくしてからお試しください。",
             "服务提供商要求稍候 (429)。请稍后重试。"]
        case .realCall:
            ["Testar com uma chamada real (pode custar alguns cêntimos)",
             "Test with a Real Call (May Cost a Few Cents)",
             "Probar con una llamada real (puede costar unos céntimos)",
             "Tester avec un appel réel (peut coûter quelques centimes)",
             "Mit einer echten Anfrage testen (kann einige Cent kosten)",
             "実際の呼び出しでテスト（少額の料金がかかる場合があります）",
             "使用实际调用测试（可能产生少量费用）"]
        case .rejectedKey:
            ["A chave foi recusada (\\(status)). Confirma que está correta e ativa.",
             "The key was rejected (\\(status)). Check that it's correct and active.",
             "Se ha rechazado la clave (\\(status)). Comprueba que sea correcta y siga activa.",
             "La clé a été refusée (\\(status)). Vérifiez qu’elle est correcte et active.",
             "Der Schlüssel wurde abgelehnt (\\(status)). Prüfe, ob er korrekt und aktiv ist.",
             "キーが拒否されました（\\(status)）。キーが正しく、有効であることを確認してください。",
             "密钥被拒绝 (\\(status))。请确认密钥正确且仍然有效。"]
        case .rejectedTest:
            ["O fornecedor recusou o pedido de teste (\\(status))",
             "The provider rejected the test request (\\(status))",
             "El proveedor ha rechazado la solicitud de prueba (\\(status))",
             "Le fournisseur a refusé la demande de test (\\(status))",
             "Der Anbieter hat die Testanfrage abgelehnt (\\(status))",
             "プロバイダーがテストリクエストを拒否しました（\\(status)）",
             "服务提供商拒绝了测试请求 (\\(status))"]
        case .rejectedTestTooltip:
            ["O fornecedor recusou o pedido de teste.",
             "The provider rejected the test request.",
             "El proveedor ha rechazado la solicitud de prueba.",
             "Le fournisseur a refusé la demande de test.",
             "Der Anbieter hat die Testanfrage abgelehnt.",
             "プロバイダーがテストリクエストを拒否しました。",
             "服务提供商拒绝了测试请求。"]
        case .retryFragment:
            ["Tenta novamente",
             "Try again",
             "Vuelve a intentarlo",
             "Réessayez",
             "Versuche es gleich noch einmal",
             "しばらくしてからお試しください",
             "重试"]
        case .retrying:
            ["Está a demorar. A tentar novamente…",
             "Taking too long, trying again…",
             "Está tardando demasiado; vuelvo a intentarlo…",
             "Délai trop long. Nouvelle tentative…",
             "Es dauert zu lange. Neuer Versuch …",
             "応答に時間がかかっているため、再試行しています…",
             "等待时间较长，正在重试…"]
        case .screenNotVerified:
            ["Não consegui verificar o resultado no ecrã. Não repeti a ação.",
             "I could not verify the result on screen. I did not repeat the action.",
             "No he podido verificar el resultado en pantalla. No he repetido la acción.",
             "Je n’ai pas pu vérifier le résultat à l’écran. Je n’ai pas répété l’action.",
             "Ich konnte das Ergebnis auf dem Bildschirm nicht überprüfen. Ich habe die Aktion nicht wiederholt.",
             "画面上の結果を確認できませんでした。操作は繰り返していません。",
             "我无法核实屏幕上的结果，没有重复执行操作。"]
        case .scroll:
            ["A deslocar a página. Diz «para» para parar.",
             "Scrolling the page. Say “para” to stop.",
             "Desplazando la página. Di «para» para detener el desplazamiento.",
             "Je fais défiler la page. Dites « para » pour arrêter.",
             "Die Seite wird gescrollt. Sage „para“, um zu stoppen.",
             "ページをスクロールしています。止めるには「para」と言ってください。",
             "正在滚动页面。如需停止，请说“para”。"]
        case .serverError:
            ["O servidor do fornecedor falhou (\\(status)). Tenta novamente daqui a pouco.",
             "The provider's server failed (\\(status)). Try again in a moment.",
             "El servidor del proveedor ha fallado (\\(status)). Vuelve a intentarlo en unos instantes.",
             "Le serveur du fournisseur a rencontré une erreur (\\(status)). Réessayez dans quelques instants.",
             "Fehler auf dem Server des Anbieters (\\(status)). Versuche es gleich noch einmal.",
             "プロバイダーのサーバーでエラーが発生しました（\\(status)）。しばらくしてからお試しください。",
             "服务提供商的服务器发生错误 (\\(status))。请稍后重试。"]
        case .serverUnreachable:
            ["Não foi possível contactar o servidor. Confirma o endereço do fornecedor e a ligação à Internet.",
             "Couldn't reach the server. Check the provider address and your internet connection.",
             "No se ha podido contactar con el servidor. Comprueba la dirección del proveedor y tu conexión a Internet.",
             "Impossible de joindre le serveur. Vérifiez l’adresse du fournisseur et votre connexion Internet.",
             "Der Server war nicht erreichbar. Prüfe die Anbieteradresse und deine Internetverbindung.",
             "サーバーに接続できませんでした。プロバイダーのアドレスとインターネット接続を確認してください。",
             "无法连接到服务器。请检查服务提供商地址和网络连接。"]
        case .shortcutStop:
            ["Interrompido (atalho)",
             "Interrupted (shortcut)",
             "Interrumpido (atajo)",
             "Interrompu (raccourci)",
             "Unterbrochen (Tastenkürzel)",
             "中断しました（ショートカット）",
             "已中断（快捷键）"]
        case .signIn:
            ["Iniciar sessão com o ChatGPT",
             "Sign In with ChatGPT",
             "Iniciar sesión con ChatGPT",
             "Se connecter avec ChatGPT",
             "Mit ChatGPT anmelden",
             "ChatGPT でサインイン",
             "使用 ChatGPT 登录"]
        case .signInAgain:
            ["Volta a iniciar sessão com o ChatGPT.",
             "Sign in with ChatGPT again.",
             "Vuelve a iniciar sesión con ChatGPT.",
             "Reconnectez-vous avec ChatGPT.",
             "Melde dich erneut mit ChatGPT an.",
             "ChatGPT にもう一度サインインしてください。",
             "请重新使用 ChatGPT 登录。"]
        case .signInToUse:
            ["Inicia sessão com o ChatGPT para usar este fornecedor.",
             "Sign in with ChatGPT to use this provider.",
             "Inicia sesión con ChatGPT para usar este proveedor.",
             "Connectez-vous avec ChatGPT pour utiliser ce fournisseur.",
             "Melde dich bei ChatGPT an, um diesen Anbieter zu verwenden.",
             "このプロバイダーを使用するには ChatGPT にサインインしてください。",
             "请使用 ChatGPT 登录以使用此服务提供商。"]
        case .text:
            ["Texto",
             "Text",
             "Texto",
             "Texte",
             "Text",
             "テキスト",
             "文本"]
        case .timeout:
            ["O servidor demorou demasiado a responder. Tenta novamente daqui a pouco.",
             "The server took too long to respond. Try again in a moment.",
             "El servidor ha tardado demasiado en responder. Vuelve a intentarlo en unos instantes.",
             "Le serveur a mis trop de temps à répondre. Réessayez dans quelques instants.",
             "Der Server hat nicht rechtzeitig geantwortet. Versuche es gleich noch einmal.",
             "サーバーが時間内に応答しませんでした。しばらくしてからお試しください。",
             "服务器响应超时。请稍后重试。"]
        case .usageLimit:
            ["Atingiste o limite de utilização do ChatGPT. Nas definições de utilização do ChatGPT, verifica os limites do teu plano e desta aplicação.",
             "You've reached your ChatGPT usage limit. Check the limits for your plan and for this app in ChatGPT's usage settings.",
             "Has alcanzado el límite de uso de ChatGPT. Comprueba los límites de tu plan y de esta aplicación en los ajustes de uso de ChatGPT.",
             "Vous avez atteint votre limite d’utilisation de ChatGPT. Consultez les limites de votre abonnement et de cette application dans les paramètres d’utilisation de ChatGPT.",
             "Dein ChatGPT-Nutzungslimit ist erreicht. Prüfe die Limits für deinen Tarif und diese App in den Nutzungseinstellungen von ChatGPT.",
             "ChatGPT の利用上限に達しました。ChatGPT の利用状況設定で、プランとこのアプリの上限を確認してください。",
             "已达到 ChatGPT 用量上限。请在 ChatGPT 的使用设置中查看套餐和此应用的限额。"]
        case .voice:
            ["Voz",
             "Voice",
             "Voz",
             "Voix",
             "Stimme",
             "音声",
             "语音"]
        case .voiceStop:
            ["Interrompido (voz)",
             "Interrupted (voice)",
             "Interrumpido (voz)",
             "Interrompu (voix)",
             "Unterbrochen (Sprache)",
             "中断しました（音声）",
             "已中断（语音）"]
        case .writing:
            ["A escrever",
             "Writing",
             "Escribiendo",
             "Saisie en cours",
             "Schreibe",
             "テキストを入力中",
             "正在写入"]
        }
    }

    func expected(language: InterfaceLanguage) -> String {
        switch language {
        case .portuguese: values[0]
        case .english: values[1]
        case .spanish: values[2]
        case .french: values[3]
        case .german: values[4]
        case .japanese: values[5]
        case .chinese: values[6]
        }
    }
}

func runtimeExpected(_ fixture: RuntimeDisplayFixture, legacy: @autoclosure () -> String,
                     language: InterfaceLanguage = .current()) -> String {
    #if os(Windows)
    return fixture.expected(language: language)
    #else
    return legacy()
    #endif
}

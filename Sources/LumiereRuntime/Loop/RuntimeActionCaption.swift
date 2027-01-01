import LumiereCore

/// Closed, display-only Windows progress vocabulary. Do not retain the Action:
/// associated values can include untrusted text, URLs, application names,
/// credentials or coordinates. These captions never imply a verified result.
enum RuntimeActionCaption: CaseIterable, Equatable, RuntimeCapsuleMessage {
    case click, moveMouse, drag, scroll, typeText, press
    case openApplication, openURL, activate, performElementAction, setValue, wait

    init(action: Action) {
        switch action {
        case .click: self = .click
        case .moveMouse: self = .moveMouse
        case .drag: self = .drag
        case .scroll: self = .scroll
        case .typeText: self = .typeText
        case .press: self = .press
        case .openApplication: self = .openApplication
        case .openURL: self = .openURL
        case .activate: self = .activate
        case .performElementAction: self = .performElementAction
        case .setValue: self = .setValue
        case .wait: self = .wait
        }
    }

    func text(for language: InterfaceLanguage) -> String {
        switch self {
        case .click:
            switch language {
            case .portuguese: "A clicar"
            case .english: "Clicking"
            case .spanish: "Haciendo clic"
            case .french: "Clic en cours"
            case .german: "Klick wird ausgeführt"
            case .japanese: "クリック中"
            case .chinese: "正在点击"
            }
        case .moveMouse:
            switch language {
            case .portuguese: "A mover o ponteiro"
            case .english: "Moving the pointer"
            case .spanish: "Moviendo el puntero"
            case .french: "Déplacement du pointeur"
            case .german: "Zeiger wird bewegt"
            case .japanese: "ポインターを移動中"
            case .chinese: "正在移动指针"
            }
        case .drag:
            switch language {
            case .portuguese: "A arrastar"
            case .english: "Dragging"
            case .spanish: "Arrastrando"
            case .french: "Glissement en cours"
            case .german: "Ziehvorgang läuft"
            case .japanese: "ドラッグ中"
            case .chinese: "正在拖动"
            }
        case .scroll:
            switch language {
            case .portuguese: "A deslocar o conteúdo"
            case .english: "Scrolling"
            case .spanish: "Desplazando el contenido"
            case .french: "Défilement en cours"
            case .german: "Inhalt wird gescrollt"
            case .japanese: "スクロール中"
            case .chinese: "正在滚动"
            }
        case .typeText:
            switch language {
            case .portuguese: "A escrever"
            case .english: "Typing"
            case .spanish: "Escribiendo"
            case .french: "Saisie du texte"
            case .german: "Text wird eingegeben"
            case .japanese: "テキストを入力中"
            case .chinese: "正在输入文本"
            }
        case .press:
            switch language {
            case .portuguese: "A usar o teclado"
            case .english: "Using the keyboard"
            case .spanish: "Usando el teclado"
            case .french: "Utilisation du clavier"
            case .german: "Tastatureingabe läuft"
            case .japanese: "キーを入力中"
            case .chinese: "正在使用键盘"
            }
        case .openApplication:
            switch language {
            case .portuguese: "A abrir a aplicação"
            case .english: "Opening the application"
            case .spanish: "Abriendo la aplicación"
            case .french: "Ouverture de l’application"
            case .german: "Anwendung wird geöffnet"
            case .japanese: "アプリを起動中"
            case .chinese: "正在打开应用"
            }
        case .openURL:
            switch language {
            case .portuguese: "A abrir a ligação"
            case .english: "Opening the link"
            case .spanish: "Abriendo el enlace"
            case .french: "Ouverture du lien"
            case .german: "Link wird geöffnet"
            case .japanese: "リンクを開いています"
            case .chinese: "正在打开链接"
            }
        case .activate:
            switch language {
            case .portuguese: "A mudar de aplicação"
            case .english: "Switching applications"
            case .spanish: "Cambiando de aplicación"
            case .french: "Changement d’application"
            case .german: "Anwendung wird gewechselt"
            case .japanese: "アプリを切り替え中"
            case .chinese: "正在切换应用"
            }
        case .performElementAction:
            switch language {
            case .portuguese: "A utilizar o controlo"
            case .english: "Using the control"
            case .spanish: "Usando el control"
            case .french: "Utilisation de la commande"
            case .german: "Bedienelement wird verwendet"
            case .japanese: "コントロールを操作中"
            case .chinese: "正在操作控件"
            }
        case .setValue:
            switch language {
            case .portuguese: "A preencher o campo"
            case .english: "Filling in the field"
            case .spanish: "Rellenando el campo"
            case .french: "Saisie dans le champ"
            case .german: "Feld wird ausgefüllt"
            case .japanese: "フィールドを入力中"
            case .chinese: "正在填写字段"
            }
        case .wait:
            switch language {
            case .portuguese: "A aguardar"
            case .english: "Waiting"
            case .spanish: "Esperando"
            case .french: "En attente"
            case .german: "Warten"
            case .japanese: "待機中"
            case .chinese: "正在等待"
            }
        }
    }
}

import LumiereCore

/// A display-only description. Resolve against the acknowledged interface language
/// at presentation, independently of speech, model context or action authority.
protocol RuntimeCapsuleMessage: Sendable {
    func text(for language: InterfaceLanguage) -> String
}

/// Fixed safety and status messages kept separate from arbitrary provider text.
enum RuntimeInterfaceNotice: CaseIterable, RuntimeCapsuleMessage {
    case unverifiedUndoRedo, approvedWindowChanged, targetChangedBeforeClick
    case unreadableNextStep, failedFollowingWrite
    case menuCommandBlocked, menuAlreadyExpanded, menuAlreadyCollapsed
    case previousReadPending, unmatchedReceipt, unverifiedEffect, changeNotConfirmedInTime, screenResultUnverified, selectionAlreadySatisfied, wholeValueAlreadySatisfied
    case knownFolderAlreadyOpen, knownFolderOpened, knownFolderNotSent, knownFolderUnsupported, knownFolderUnconfirmed
    case noNativeInputEvents, partialNativeInput, continuousScrollUnsupported

    /// Select only the existing Portuguese/English speech wording using the
    /// supplied speech languages, not InterfaceLanguage or the system UI.
    func speechText(preferredLanguages: [String]) -> String {
        appText(text(for: .portuguese), text(for: .english), preferredLanguages: preferredLanguages)
    }

    func text(for language: InterfaceLanguage) -> String {
        switch self {
        case .unverifiedUndoRedo:
            switch language {
            case .portuguese: "Não consigo verificar que alteração seria desfeita ou refeita nesta aplicação. Não executei o comando Desfazer ou Refazer. Usa a opção Desfazer ou Refazer da própria aplicação, se estiver disponível e corresponder à alteração que pretendes."
            case .english: "I can't verify which change this application would undo or redo. I did not send the command. Use the application's own Undo or Redo if it applies to the change you want."
            case .spanish: "No puedo verificar qué cambio se desharía o reharía en esta aplicación. No he enviado el comando. Usa Deshacer o Rehacer en la propia aplicación si la opción está disponible y corresponde al cambio que quieres."
            case .french: "Je ne peux pas vérifier quelle modification serait annulée ou rétablie dans cette application. Je n’ai pas envoyé la commande. Utilise Annuler ou Rétablir dans l’application si l’option est disponible et correspond à la modification voulue."
            case .german: "Ich kann nicht überprüfen, welche Änderung diese Anwendung rückgängig machen oder wiederherstellen würde. Der Befehl wurde nicht gesendet. Nutze die entsprechende Funktion der Anwendung, wenn sie verfügbar ist und die gewünschte Änderung betrifft."
            case .japanese: "このアプリでどの変更が取り消されるか、またはやり直されるかを確認できません。コマンドは送信していません。アプリに「元に戻す」または「やり直す」があり、目的の変更が対象であれば、その機能を使ってください。"
            case .chinese: "无法验证此应用会撤销或重做哪项更改，因此未发送命令。如果应用本身提供“撤销”或“重做”，且操作针对所需的更改，请使用该功能。"
            }
        case .approvedWindowChanged:
            switch language {
            case .portuguese: "A janela aprovada mudou ou não foi possível verificar o alvo. Faz um novo pedido para mudar de aplicação."
            case .english: "The approved window changed or the target could not be verified. Make a new request to switch applications."
            case .spanish: "La ventana aprobada ha cambiado o no se ha podido verificar el destino. Haz una nueva solicitud para cambiar de aplicación."
            case .french: "La fenêtre approuvée a changé ou la cible n’a pas pu être vérifiée. Fais une nouvelle demande pour changer d’application."
            case .german: "Das bestätigte Fenster hat sich geändert oder das Ziel konnte nicht überprüft werden. Stelle eine neue Anfrage, um die Anwendung zu wechseln."
            case .japanese: "承認したウィンドウが変わったか、操作対象を確認できませんでした。アプリを切り替えるには、新たにリクエストしてください。"
            case .chinese: "已批准的窗口已更改，或无法验证目标。如需切换应用，请重新发出请求。"
            }
        case .targetChangedBeforeClick:
            switch language {
            case .portuguese: "A janela mudou quando ia clicar. Tenta novamente."
            case .english: "The window changed while I was about to click. Try again."
            case .spanish: "La ventana ha cambiado justo antes del clic. Inténtalo de nuevo."
            case .french: "La fenêtre a changé juste avant le clic. Réessaie."
            case .german: "Das Fenster hat sich unmittelbar vor dem Klick geändert. Versuche es erneut."
            case .japanese: "クリックする直前にウィンドウが変わりました。もう一度試してください。"
            case .chinese: "即将点击时窗口发生了变化。请重试。"
            }
        case .unreadableNextStep:
            switch language {
            case .portuguese: "O modelo de texto voltou a enviar uma etapa que não consegui interpretar. Parei sem executar o resto do pedido."
            case .english: "The text model sent another step I could not read. I stopped without carrying out the rest of the request."
            case .spanish: "El modelo de texto ha vuelto a enviar un paso que no he podido interpretar. Me he detenido sin ejecutar el resto de la solicitud."
            case .french: "Le modèle de texte a de nouveau envoyé une étape que je n’ai pas pu interpréter. Je me suis arrêté sans effectuer le reste de la demande."
            case .german: "Das Textmodell hat erneut einen Schritt gesendet, den ich nicht lesen konnte. Ich habe angehalten, ohne den Rest der Anfrage auszuführen."
            case .japanese: "テキストモデルから再び解釈できない手順が送られたため、残りの手順を実行せずに停止しました。"
            case .chinese: "文本模型再次发来了无法解析的步骤。我已停止，未执行请求的剩余部分。"
            }
        case .failedFollowingWrite:
            switch language {
            case .portuguese: "Escrevi o texto, mas o passo seguinte falhou."
            case .english: "I wrote the text, but the next step failed."
            case .spanish: "He escrito el texto, pero el paso siguiente ha fallado."
            case .french: "J’ai saisi le texte, mais l’étape suivante a échoué."
            case .german: "Der Text wurde eingegeben, aber der nächste Schritt ist fehlgeschlagen."
            case .japanese: "テキストは入力しましたが、その次の手順に失敗しました。"
            case .chinese: "文本已输入，但下一步失败了。"
            }
        case .menuCommandBlocked:
            switch language {
            case .portuguese: "Não executei o comando de menu porque não consegui confirmar o alvo ou a autorização."
            case .english: "I did not run the menu command because I could not confirm the target or the authorization."
            case .spanish: "No he ejecutado el comando de menú porque no he podido confirmar el destino o la autorización."
            case .french: "Je n’ai pas exécuté la commande du menu car je n’ai pas pu confirmer la cible ou l’autorisation."
            case .german: "Der Menübefehl wurde nicht ausgeführt, weil das Ziel oder die Berechtigung nicht bestätigt werden konnte."
            case .japanese: "対象または許可を確認できなかったため、メニューコマンドは実行していません。"
            case .chinese: "未能确认目标或授权，因此未执行菜单命令。"
            }
        case .menuAlreadyExpanded:
            switch language {
            case .portuguese: "O menu já estava aberto. Não alterei nada."
            case .english: "The menu was already open. I did not change anything."
            case .spanish: "El menú ya estaba abierto. No he cambiado nada."
            case .french: "Le menu était déjà ouvert. Je n’ai rien modifié."
            case .german: "Das Menü war bereits geöffnet. Ich habe nichts geändert."
            case .japanese: "メニューはすでに開いていました。何も変更していません。"
            case .chinese: "菜单原本已打开。未做任何更改。"
            }
        case .menuAlreadyCollapsed:
            switch language {
            case .portuguese: "O menu já estava fechado. Não alterei nada."
            case .english: "The menu was already closed. I did not change anything."
            case .spanish: "El menú ya estaba cerrado. No he cambiado nada."
            case .french: "Le menu était déjà fermé. Je n’ai rien modifié."
            case .german: "Das Menü war bereits geschlossen. Ich habe nichts geändert."
            case .japanese: "メニューはすでに閉じていました。何も変更していません。"
            case .chinese: "菜单原本已关闭。未做任何更改。"
            }
        case .previousReadPending:
            switch language {
            case .portuguese: "A leitura anterior ainda não terminou. Não enviei nenhuma ação."
            case .english: "The previous read has not finished. I did not send an action."
            case .spanish: "La lectura anterior aún no ha terminado. No he enviado ninguna acción."
            case .french: "La lecture précédente n’est pas encore terminée. Je n’ai envoyé aucune action."
            case .german: "Der vorherige Lesevorgang ist noch nicht abgeschlossen. Ich habe keine Aktion gesendet."
            case .japanese: "前回の読み取りがまだ完了していません。操作は送信していません。"
            case .chinese: "上一次读取尚未完成。我没有发送任何操作。"
            }
        case .unmatchedReceipt:
            switch language {
            case .portuguese: "Não consegui associar o resultado à etapa. Não avancei."
            case .english: "I could not match the result to this step. I did not continue."
            case .spanish: "No he podido vincular el resultado con este paso. No he continuado."
            case .french: "Je n’ai pas pu rattacher le résultat à cette étape. Je n’ai pas continué."
            case .german: "Ich konnte das Ergebnis diesem Schritt nicht zuordnen. Ich bin nicht zum nächsten Schritt übergegangen."
            case .japanese: "結果がこの手順のものか確認できなかったため、先には進みませんでした。"
            case .chinese: "我无法确认结果对应的是这一步，因此没有继续。"
            }
        case .wholeValueAlreadySatisfied:
            switch language {
            case .portuguese: "O campo já continha exatamente o texto pretendido. Parei aqui, sem o alterar."
            case .english: "The field already contained the exact requested text. I stopped without changing it."
            case .spanish: "El campo ya contenía exactamente el texto solicitado. Me he detenido sin modificarlo."
            case .french: "Le champ contenait déjà exactement le texte demandé. Je me suis arrêté sans le modifier."
            case .german: "Das Feld enthielt bereits exakt den gewünschten Text. Ich habe angehalten, ohne ihn zu ändern."
            case .japanese: "入力欄には指定されたテキストと完全に一致する内容がすでに入っていました。変更せずに停止しました。"
            case .chinese: "该字段已包含完全一致的所需文本。我已停止，没有修改它。"
            }
        case .selectionAlreadySatisfied:
            switch language {
            case .portuguese: "O elemento já estava selecionado. Parei aqui, sem alterar a seleção."
            case .english: "That item was already selected. I stopped without changing the selection."
            case .spanish: "Ese elemento ya estaba seleccionado. Me he detenido sin cambiar la selección."
            case .french: "Cet élément était déjà sélectionné. Je me suis arrêté sans modifier la sélection."
            case .german: "Dieses Element war bereits ausgewählt. Ich habe angehalten, ohne die Auswahl zu ändern."
            case .japanese: "その項目はすでに選択されていました。選択を変更せずに停止しました。"
            case .chinese: "该项已处于选中状态。我已停止，没有更改选择。"
            }
        case .knownFolderAlreadyOpen:
            switch language {
            case .portuguese: "A pasta pedida já estava aberta. Não voltei a abri-la."
            case .english: "The requested folder was already open. I did not open it again."
            case .spanish: "La carpeta solicitada ya estaba abierta. No la he vuelto a abrir."
            case .french: "Le dossier demandé était déjà ouvert. Je ne l’ai pas ouvert de nouveau."
            case .german: "Der gewünschte Ordner war bereits geöffnet. Ich habe ihn nicht erneut geöffnet."
            case .japanese: "指定されたフォルダーはすでに開いていました。開き直す操作は行いませんでした。"
            case .chinese: "所需文件夹已经打开。我没有再次打开它。"
            }
        case .knownFolderOpened:
            switch language {
            case .portuguese: "A pasta pedida está aberta."
            case .english: "The requested folder is open."
            case .spanish: "La carpeta solicitada está abierta."
            case .french: "Le dossier demandé est ouvert."
            case .german: "Der gewünschte Ordner ist geöffnet."
            case .japanese: "指定されたフォルダーが開いています。"
            case .chinese: "所需文件夹已打开。"
            }
        case .knownFolderNotSent:
            switch language {
            case .portuguese: "Não consegui verificar a pasta. Não enviei nenhuma ação. Faz um pedido específico para abrir a pasta."
            case .english: "I could not verify the folder. I did not send an action. Make a separate request to open the folder."
            case .spanish: "No he podido verificar la carpeta. No he enviado ninguna acción. Haz una petición específica para abrir la carpeta."
            case .french: "Je n’ai pas pu vérifier le dossier. Je n’ai envoyé aucune action. Fais une demande distincte pour ouvrir le dossier."
            case .german: "Ich konnte den Ordner nicht überprüfen. Es wurde keine Aktion gesendet. Bitte fordere das Öffnen des Ordners separat an."
            case .japanese: "フォルダーを確認できなかったため、操作は送信していません。フォルダーを開くよう別途リクエストしてください。"
            case .chinese: "我无法验证该文件夹，没有发送任何操作。请单独请求打开该文件夹。"
            }
        case .knownFolderUnsupported:
            switch language {
            case .portuguese: "Esta pasta virtual ainda não pode ser verificada. Não enviei nenhuma ação."
            case .english: "This virtual folder cannot yet be verified. I did not send an action."
            case .spanish: "Esta carpeta virtual aún no se puede verificar. No he enviado ninguna acción."
            case .french: "Ce dossier virtuel ne peut pas encore être vérifié. Je n’ai envoyé aucune action."
            case .german: "Dieser virtuelle Ordner kann noch nicht überprüft werden. Es wurde keine Aktion gesendet."
            case .japanese: "この仮想フォルダーはまだ確認できません。操作は送信していません。"
            case .chinese: "此虚拟文件夹目前无法验证。我没有发送任何操作。"
            }
        case .knownFolderUnconfirmed:
            switch language {
            case .portuguese: "Não consegui confirmar se a pasta pedida abriu. Não repeti a ação."
            case .english: "I could not confirm whether the requested folder opened. I did not repeat the action."
            case .spanish: "No he podido confirmar si se abrió la carpeta solicitada. No he repetido la acción."
            case .french: "Je n’ai pas pu confirmer l’ouverture du dossier demandé. Je n’ai pas répété l’action."
            case .german: "Ich konnte nicht bestätigen, ob der gewünschte Ordner geöffnet wurde. Ich habe die Aktion nicht wiederholt."
            case .japanese: "指定されたフォルダーが開いたか確認できませんでした。操作は繰り返していません。"
            case .chinese: "我无法确认所需文件夹是否已打开。我没有重复操作。"
            }
        case .noNativeInputEvents:
            switch language {
            case .portuguese: "O Windows não aceitou eventos de teclado ou rato desta operação. Parei sem a repetir."
            case .english: "Windows accepted no keyboard or mouse events from this operation. I stopped without repeating it."
            case .spanish: "Windows no ha aceptado eventos de teclado o ratón de esta operación. Me he detenido sin repetirla."
            case .french: "Windows n’a accepté aucun événement de clavier ou de souris pour cette opération. Je me suis arrêté sans la répéter."
            case .german: "Windows hat keine Tastatur- oder Mausereignisse dieses Vorgangs angenommen. Ich habe ihn nicht wiederholt."
            case .japanese: "この操作のキーボードまたはマウス入力は Windows に受理されませんでした。操作は繰り返さずに停止しました。"
            case .chinese: "Windows 未接受此操作的键盘或鼠标输入事件。我已停止，没有重复操作。"
            }
        case .partialNativeInput:
            switch language {
            case .portuguese: "Uma parte da operação pode ter sido aplicada. Não repeti a ação. Verifica o estado da aplicação."
            case .english: "Part of the operation may have been applied. I did not repeat it. Check the current application state."
            case .spanish: "Es posible que parte de la operación se haya aplicado. No la he repetido. Comprueba el estado actual de la aplicación."
            case .french: "Une partie de l’opération a peut-être été appliquée. Je ne l’ai pas répétée. Vérifie l’état actuel de l’application."
            case .german: "Ein Teil des Vorgangs wurde möglicherweise ausgeführt. Ich habe ihn nicht wiederholt. Prüfe den aktuellen Zustand der Anwendung."
            case .japanese: "操作の一部が実行された可能性があります。操作は繰り返していません。アプリの現在の状態を確認してください。"
            case .chinese: "此操作可能已部分执行。我没有重复操作。请检查应用的当前状态。"
            }
        case .continuousScrollUnsupported:
            switch language {
            case .portuguese: "Não é possível verificar a deslocação contínua neste alvo. Parei sem repetir a ação."
            case .english: "Continuous scrolling cannot be verified for this target. I stopped without repeating the action."
            case .spanish: "No se puede verificar el desplazamiento continuo en este objetivo. Me he detenido sin repetir la acción."
            case .french: "Le défilement continu ne peut pas être vérifié sur cette cible. Je me suis arrêté sans répéter l’action."
            case .german: "Kontinuierliches Scrollen lässt sich für dieses Ziel nicht verifizieren. Ich habe angehalten, ohne den Vorgang zu wiederholen."
            case .japanese: "この対象で連続スクロールを確認できません。操作を繰り返さずに停止しました。"
            case .chinese: "无法验证此目标的连续滚动操作。我已停止，没有重复操作。"
            }
        case .unverifiedEffect:
            switch language {
            case .portuguese: "Não consegui confirmar o efeito desta etapa. Parei sem a repetir."
            case .english: "I could not confirm the effect of this step. I stopped without repeating it."
            case .spanish: "No he podido confirmar el efecto de este paso. Me he detenido sin repetirlo."
            case .french: "Je n’ai pas pu vérifier l’effet de cette étape. Je me suis arrêté sans la répéter."
            case .german: "Ich konnte die Wirkung dieses Schritts nicht bestätigen. Ich habe angehalten, ohne ihn zu wiederholen."
            case .japanese: "この手順の効果を確認できなかったため、繰り返さずに停止しました。"
            case .chinese: "我无法确认这一步的效果，已停止，没有重复操作。"
            }
        case .changeNotConfirmedInTime:
            switch language {
            case .portuguese: "A aplicação não confirmou a alteração a tempo. Não repeti a ação."
            case .english: "The application did not confirm the change in time. I did not repeat the action."
            case .spanish: "La aplicación no ha confirmado el cambio a tiempo. No he repetido la acción."
            case .french: "L’application n’a pas confirmé le changement à temps. Je n’ai pas répété l’action."
            case .german: "Die Anwendung hat die Änderung nicht rechtzeitig bestätigt. Ich habe die Aktion nicht wiederholt."
            case .japanese: "アプリが時間内に変更を確認しませんでした。操作は繰り返していません。"
            case .chinese: "应用未及时确认更改。我没有重复执行操作。"
            }
        case .screenResultUnverified:
            switch language {
            case .portuguese: "Não consegui verificar o resultado no ecrã. Não repeti a ação."
            case .english: "I could not verify the result on screen. I did not repeat the action."
            case .spanish: "No he podido verificar el resultado en pantalla. No he repetido la acción."
            case .french: "Je n’ai pas pu vérifier le résultat à l’écran. Je n’ai pas répété l’action."
            case .german: "Ich konnte das Ergebnis auf dem Bildschirm nicht überprüfen. Ich habe die Aktion nicht wiederholt."
            case .japanese: "画面上の結果を確認できませんでした。操作は繰り返していません。"
            case .chinese: "我无法核实屏幕上的结果，没有重复执行操作。"
            }
        }
    }
}

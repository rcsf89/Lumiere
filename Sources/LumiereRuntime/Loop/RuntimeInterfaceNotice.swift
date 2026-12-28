import LumiereCore

/// Fixed Windows UI notices introduced after the frozen translation catalog.
/// Not used for voice, planner context, classifier input, approval, or decision-making.
enum RuntimeInterfaceNotice: CaseIterable, Sendable {
    case previousReadPending, unmatchedReceipt, unverifiedEffect, changeNotConfirmedInTime, screenResultUnverified

    func text(for language: InterfaceLanguage) -> String {
        switch self {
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

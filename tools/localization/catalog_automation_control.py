# -*- coding: utf-8 -*-
"""Automation control preference and the mode-changed hook event."""

APP = {
    "Allow apps and scripts to control Percolate": {
        "hu": "Alkalmazások és szkriptek általi Percolate-vezérlés engedélyezése", "es": "Permitir que apps y scripts controlen Percolate", "fr": "Autoriser les apps et les scripts à contrôler Percolate", "de": "Apps und Skripten die Steuerung von Percolate erlauben", "zh-Hans": "允许 App 和脚本控制 Percolate",
        "it": "Consenti ad app e script di controllare Percolate", "ja": "App とスクリプトによる Percolate の操作を許可", "ko": "앱과 스크립트가 Percolate를 제어하도록 허용", "ru": "Разрешить приложениям и скриптам управлять Percolate", "pt-BR": "Permitir que apps e scripts controlem o Percolate", "tr": "Uygulamaların ve komut dosyalarının Percolate'yu denetlemesine izin ver", "pl": "Zezwól aplikacjom i skryptom na sterowanie Percolate", "uk": "Дозволити застосункам і скриптам керувати Percolate", "zh-Hant": "允許 App 與指令碼控制 Percolate",
    },
    "Let Shortcuts, percolate:// links, the percolate command, and AI agents start and stop keeping awake, and switch between Automatic and Manual. The menu and widgets always work.": {
        "hu": "Engedi, hogy a Parancsikonok, a percolate:// hivatkozások, a percolate parancs és az AI-ügynökök elindítsák és leállítsák az ébren tartást, valamint váltsanak az Automatikus és a Kézi mód között. A menü és a widgetek mindig működnek.",
        "es": "Permite que Atajos, los enlaces percolate://, el comando percolate y los agentes de IA inicien y detengan el modo despierto, y cambien entre Automático y Manual. El menú y los widgets siempre funcionan.",
        "fr": "Permet à Raccourcis, aux liens percolate://, à la commande percolate et aux agents IA de démarrer et d’arrêter le maintien en éveil, et de basculer entre Automatique et Manuel. Le menu et les widgets fonctionnent toujours.",
        "de": "Erlaubt Kurzbefehlen, percolate://-Links, dem Befehl percolate und KI-Agenten, das Wachhalten zu starten und zu beenden und zwischen Automatisch und Manuell zu wechseln. Das Menü und die Widgets funktionieren immer.",
        "zh-Hans": "允许“快捷指令”、percolate:// 链接、percolate 命令和 AI 智能体开始和停止保持唤醒，并在“自动”和“手动”之间切换。菜单和小组件始终可用。",
        "it": "Consente a Comandi rapidi, ai link percolate://, al comando percolate e agli agenti IA di avviare e interrompere il mantenimento dello stato di veglia e di passare tra Auto e Manuale. Il menu e i widget funzionano sempre.",
        "ja": "ショートカット、percolate:// リンク、percolate コマンド、AI エージェントによるスリープ防止の開始と停止、および自動と手動の切り替えを許可します。メニューとウィジェットは常に使えます。",
        "ko": "단축어, percolate:// 링크, percolate 명령, AI 에이전트가 깨어 있게 유지하는 기능을 시작하고 중지하며 자동과 수동 간에 전환할 수 있게 합니다. 메뉴와 위젯은 항상 작동합니다.",
        "ru": "Позволяет Быстрым командам, ссылкам percolate://, команде percolate и ИИ-агентам включать и выключать режим «Не засыпать», а также переключать режимы «Авто» и «Вручную». Меню и виджеты работают всегда.",
        "pt-BR": "Permite que Atalhos, links percolate://, o comando percolate e agentes de IA iniciem e parem de manter o Mac acordado e alternem entre Automático e Manual. O menu e os widgets sempre funcionam.",
        "tr": "Kısayollar'ın, percolate:// bağlantılarının, percolate komutunun ve yapay zeka aracılarının uyanık tutmayı başlatıp durdurmasına ve Otomatik ile Manuel arasında geçiş yapmasına izin verir. Menü ve widget'lar her zaman çalışır.",
        "pl": "Pozwala Skrótom, linkom percolate://, poleceniu percolate i agentom AI włączać oraz wyłączać utrzymywanie w stanie czuwania, a także przełączać tryby Auto i Ręcznie. Menu i widżety działają zawsze.",
        "uk": "Дозволяє Швидким командам, посиланням percolate://, команді percolate та ШІ-агентам вмикати й вимикати режим «Не дати заснути», а також перемикати режими «Авто» і «Вручну». Меню та віджети працюють завжди.",
        "zh-Hant": "允許捷徑、percolate:// 連結、percolate 指令與 AI 智能體啟動和停止保持喚醒，並在自動與手動之間切換。選單和小工具一律可用。",
    },
}

CORE = {
    "Mode changed": {
        "hu": "Mód megváltozott", "es": "Modo cambiado", "fr": "Mode changé", "de": "Modus gewechselt", "zh-Hans": "模式已变化",
        "it": "Modalità cambiata", "ja": "モード変更", "ko": "모드 변경됨", "ru": "Режим изменён", "pt-BR": "Modo alterado", "tr": "Mod değişti", "pl": "Zmiana trybu", "uk": "Режим змінено", "zh-Hant": "模式已變更",
    },
}

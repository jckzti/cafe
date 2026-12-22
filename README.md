# ☕ Café

App de barra de menus para macOS com as coisas que o Mac até faz, mas esconde ou faz de um jeito ruim.

Nativo (AppKit + SwiftUI), sem dependências, sem telemetria e sem acesso à internet.

*A small native macOS menu bar app: launcher, clipboard history, resource usage, display modes and keep-awake with the lid closed. The interface is in Brazilian Portuguese.*

## O que faz

| Recurso | Atalho | Como funciona |
| --- | --- | --- |
| **Buscar** | ⌥ Espaço | Abre apps, projetos no VS Code, comandos do Café e itens copiados |
| **Área de transferência** | ⌃⌘V | Últimos 20 textos, só em memória. Ignora o que gerenciadores de senha marcam como secreto |
| **Print como arquivo** | ⌥4 | Seleciona uma área e copia como arquivo, para colar onde imagem colada não é aceita |
| **Não suspender ao fechar a tampa** | | Mantém o Mac acordado sem monitor externo. Volta ao normal ao sair do app |
| **Consumo** | | CPU, memória e energia somados por app. Só mede quando você abre |
| **Monitor** | | Troca resolução e taxa de monitores externos |
| **Clawd** | | Bonequinho que avisa quando uma sessão do Claude Code está te esperando (opcional). Clique abre o Claude, arrastar só muda de lugar |

## Instalar

Precisa de um Mac com Apple Silicon, macOS 14 ou mais novo e as Command Line Tools (`xcode-select --install`). Não precisa do Xcode.

```bash
git clone https://github.com/jckzti/cafe.git
cd cafe
./build.sh
```

O `build.sh` compila, **substitui** o `/Applications/Café.app` se já existir e abre o app.

A assinatura é local (ad hoc), sem conta de desenvolvedor da Apple. Por isso o macOS pode pedir as permissões de novo depois de cada build.

## Permissões

- **Gravação de Tela:** só para o print como arquivo.
- **Senha de administrador:** só se você ligar "Não suspender ao fechar a tampa", e uma única vez. O Café cria `/etc/sudoers.d/cafe-pmset`, que libera sem senha apenas `pmset -a disablesleep 0` e `pmset -a disablesleep 1`. O código está em [`Sources/Power.swift`](Sources/Power.swift).

## Adaptar para você

- **Pasta de projetos:** a busca lista as pastas de `~/Documents/Desenvolvimento`. Troque em `ProjectCatalog.root`, no [`Sources/Launcher.swift`](Sources/Launcher.swift).
- **Atalhos:** ficam em `applicationDidFinishLaunching`, no [`Sources/main.swift`](Sources/main.swift).

### Ligar o Clawd

Sem esta configuração ele simplesmente não aparece. Precisa do `jq` (`brew install jq`).

1. Copie o script:

   ```bash
   mkdir -p ~/.claude/hooks && cp extras/claude-espera.sh ~/.claude/hooks/
   ```

2. Em `~/.claude/settings.json`, registre o script nos eventos `UserPromptSubmit`, `PreToolUse`, `PostToolUse`, `PostToolUseFailure`, `PermissionRequest`, `Notification`, `Stop`, `StopFailure` e `SessionEnd`. Cada um fica assim:

   ```json
   {
     "hooks": {
       "Stop": [
         { "matcher": "", "hooks": [{ "type": "command", "command": "~/.claude/hooks/claude-espera.sh", "timeout": 5 }] }
       ]
     }
   }
   ```

Ele reage ao motivo da espera: comemora quando terminou, acena quando pede permissão, inclina a cabeça quando tem pergunta e passa mal quando deu erro. Depois de 10 minutos, dorme, mas o aviso continua na tela. Para ver cada um, use **Testar o Clawd** no menu.

Está na frente de alguma coisa? Arraste o Clawd ou o balão. O aviso não some, e ele lembra do lugar. **Devolver o Clawd ao canto** desfaz.

## Desinstalar

Saia do Café pelo menu, apague `/Applications/Café.app` e, se ligou a opção da tampa, remova a regra:

```bash
sudo rm /etc/sudoers.d/cafe-pmset
```

## Licença

[MIT](LICENSE). Projeto pessoal, sem vínculo com a Apple nem com a Anthropic. Claude e Clawd são da Anthropic.

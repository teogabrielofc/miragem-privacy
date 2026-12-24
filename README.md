> **DEPRECATED / DESCONTINUADO (2026-12-24) — English below**
>
> O Miragem Privacy **não é mais distribuído como app Roku separado**. A
> implementação ativa agora é o **Miragem Privacy ELF nativo integrado ao app
> Miragem** no repositório
> [`teogabrielofc/miragem`](https://github.com/teogabrielofc/miragem):
> binário ARM `miragem-privacy`, config allowlist em
> `/nvram/miragem/autostart.conf`, execução no boot após root+superroot
> (`after_root.sh`), toggle em **Ajustes → Miragem Privacy** e manager
> `GET/POST /api/privacy`.
>
> Este repositório fica **congelado/arquivado apenas como referência
> histórica** da versão 1.0.2 e do `privacy.sh`; não instale mais o app
> separado em instalações novas. O release `v1.0.2` e o código antigo
> permanecem aqui para consulta/rollback.
>
> **English:** Miragem Privacy is deprecated as a standalone Roku app. The
> active implementation is now the native `miragem-privacy` ELF integrated
> into the Miragem app (`teogabrielofc/miragem`), configured via
> `/nvram/miragem/autostart.conf`, launched after root+superroot at boot and
> controlled from Settings and `/api/privacy`. This repository is frozen/
> archived for historical reference only; do not install the standalone app
> on new setups.

# Miragem Privacy — app Roku “Dumb TV” (bloqueio de ACR/telemetria/updates)

App separado do ecossistema Miragem, **BrightScript/SceneGraph puro** (sem
binário nativo/NDK) + agente root `privacy.sh`, que aplica proteção de
privacidade na TV com root+superroot ativos e mantém apps/casting funcionando.
Este repositório é **self-contained** (não depende do repo principal
`teogabrielofc/miragem`). Repositório público:
<https://github.com/teogabrielofc/miragem-privacy> · release **v1.0.2**:
<https://github.com/teogabrielofc/miragem-privacy/releases/tag/v1.0.2>.

- **ID:** `privacy`; versão **1.0.2** (manifest `major 1 / minor 0 / build 2`;
  Roku exibe `major.minor.build`).
- **Pacote:** `dist/miragem-privacy.zip` (**339.865 B**, md5
  `8da7fbccab5254f98c8d0b543b83d425`, SHA-256
  `9750563443ffd85401a05bd98fcd0c99398e72790bba78ca20879bcac4beb469`).
- **Dependência:** manager `miragemd` em `127.0.0.1:8090` com
  `/api/tweaks/run` (root) e root+superroot de sessão.
- **Hotfix pós-1.0.2 (2026-12-24, sem bump/tag/release):** `privacy.sh` na
  raiz (**28.253 B**, md5 `083f84e817d131235b43662eb94db944`) ganhou detecção
  de capacidades e degradação segura para **Roku OS 15.3.4 build 2402**:
  IPv4 `sinkhole_only` quando `xt_string`/`REJECT` não existem, IPv6 pulado
  quando falta `ip6_tables`, `DROP` no lugar de `REJECT`, LinkDB direto sem
  overlay (corrige 10/11). O `dist/miragem-privacy.zip` 1.0.2 publicado ficou
  inalterado; o script corrigido precisa de **nova release** para ser embutido
  no pacote/app. Validado ao vivo na TV 15.3.4 (sem reboot/flash/MTD), estado
  `applied=true/state=active/limited=true`, LinkDB 11/11, hosts/DNS ativos,
  firewall IPv4 8 regras; app 1.0.1 instalado mantido (sem rebuild). Detalhes
  e evidências em [`docs/PRIVACY.md`](docs/PRIVACY.md) §6.1 e §6.

## O que faz

1. **DNS/hosts locais (sessão/RAM):** `/etc/hosts` e o hosts do chroot do
   dnsmasq (bind tmpfs, sem editar squashfs) apontam 16 domínios de
   ACR/logs/telemetria/ads/voz/update para `127.0.0.2`/`::1`; `SIGHUP`
   recarrega o dnsmasq.
2. **Firewall (sessão/RAM):** cadeias `MIRAGEM_PRIVACY`/`MIRAGEM_PRIVACY6`
   em OUTPUT rejeitam SNI/Host/QUIC em texto claro (TCP 80/443, UDP 443)
   contendo os padrões dos domínios bloqueados; loopback, LAN, link-local e
   multicast são liberados; o resto do tráfego segue normal. Em kernels sem
   `xt_string`/`REJECT` (15.3.4 build 2402) o IPv4 degrada para
   `sinkhole_only` (RETURN allowlist + `DROP 127.0.0.2/32`), usa `DROP` no
   lugar de `REJECT` e pula IPv6 sem `ip6_tables`, sem falhar o apply; o
   status expõe `mode/payload/target/v6_supported`, `limited` e
   `limitations`. Em 15.0.4 o modo completo (payload v4+v6, `REJECT`) é
   preservado.
3. **LinkDB (PERSISTENTE no NVRAM real/yaffs):** lê e grava
   `/nvram/system.conf.db` real (yaffs `/dev/mtdblock3`) **sem desmontar o
   overlay de sessão do `apps.sh`**: cria um bind alias simples de `/nvram`
   em `/tmp/miragem/privacy/nvram-real` (um bind simples não propaga o bind
   filho `/nvram/system.conf.db`), grava via `/bin/linkdbedit` no arquivo real
   **e** na cópia overlay `/nvram/system.conf.db` para a sessão atual, confere
   com `-g`, e desmonta somente o alias temporário no `trap EXIT`.
   - Chaves: desliga ACR/DAI/auto-sugestão, `AdIdTrackingDisabled=true`,
     `IsOptOutVoice=true`, `HbbTVDoNotTrack=true`, auto-update Bluetooth off
     (11 chaves de whitelist do OS).
   - **Backup persistente:** `/nvram/miragem/privacy/backup/linkdb.tsv` guarda
     os valores originais (presente/ausente) lidos do LinkDB real antes de
     alterar; não é sobrescrito em reaplicações e só é removido quando o
     restore devolve tudo ao original.
   - **Restore:** devolve as 11 chaves ao valor original no DB real e no
     overlay (idempotente). Sem overlay em `/nvram/system.conf.db` (caso da
     15.3.4), opera direto no arquivo yaffs real sem bind alias; com overlay
     usa o alias temporário de `/nvram` validado no mountinfo.
   - Depois de um reboot, o LinkDB real continua com os flags aplicados; o
     firewall/hosts/DNS são de sessão e o app os reaplica ao abrir.
4. **Preferência:** `/nvram/miragem/privacy/enabled` (`1`/`0`/ausente=auto).
   O agente também persiste uma cópia de si em
   `/nvram/miragem/privacy/privacy.sh` para o hook de remoção do `apps.sh`.
   Ao abrir, se estiver ativa/auto e inativa, aplica automaticamente;
   “Desativar e restaurar” restaura firewall/hosts/DNS e LinkDB real+overlay.

Nada é gravado em firmware/MTD/partição de boot; não há flash/MTD write nem
update de firmware. O único arquivo persistente alterado no NVRAM é o LinkDB
(`/nvram/system.conf.db`, yaffs), via `/bin/linkdbedit`, como pedido para os
flags de privacidade.

## UI

- Tema próprio (fundo escuro/menta, escudo/cadeado), PT/EN/ES automático.
- Estado (ativa/desativada/inativa/parcial/offline), métricas de firewall
  (IPv4+IPv6, regras e bloqueios), DNS/hosts, LinkDB e root/superroot.
- Ações: **Ativar/Reaplicar proteção**, **Desativar e restaurar**,
  **Atualizar status**; OK confirma, ↑↓ escolhe, Replay atualiza, Back sai.
- O status JSON mantém `linkdb.ok/matched/total` (compatível com o parser do
  app) e adiciona `linkdb.overlay_ok`, `real_ok`, `persisted`,
  `overlay_matched`, `real_matched`, `real_access`, além de `limited`,
  `limitations` e `firewall.mode/payload/target/v4_supported/v6_supported`.
  `applied` só é `true` quando firewall IPv4 tem regras (inclusive
  `sinkhole_only`), hosts/DNS e LinkDB (overlay **e** real) estão completos;
  `state=active` com `limited=true` explicita firewall degradado/IPv6 ausente.

## Estrutura

```
manifest                 título/subtítulo/ícones/splash (ui FHD/HD)
source/main.brs          entrada roSGScreen -> PrivacyScene
components/PrivacyScene.xml/.brs   UI, i18n PT/EN/ES, estado e acoes
components/PrivacyTask.xml/.brs    POST assincrono ao manager + tmp:/ resposta
images/                  icones, splash, logo, escudo (gerados por make_assets.py)
make_assets.py           gera PNGs (PIL, sem rede)
package.py               empacota dist/miragem-privacy.zip + privacy.sh em data/privacy.sh
privacy.sh               agente root (LinkDB real via bind alias; firewall/hosts sessao)
docs/PRIVACY.md          documentacao completa (mecanismo, evidencias, riscos)
tests/privacy-app.test.mjs  testes leves (estrutura, mecanismo real, zip/hash)
dist/miragem-privacy.zip artefato gerado por package.py
screenshots/             captura da UI
```

## Build/teste local (leve)

```sh
python3 package.py                 # gera dist/miragem-privacy.zip (sem rede/TV)
node --test tests/privacy-app.test.mjs
sh -n privacy.sh
```

## Instalação/uso

```sh
# na Loja do app Miragem (catálogo miragem-apps) ou via apps.sh do repo
# teogabrielofc/miragem (1.2.8+):
ROKU_HOST=192.168.1.100 bash tools/apps.sh install privacy 709724
# ou via manager: POST /api/store/package/privacy + POST /api/apps/install/privacy?slot=709724
```

Use um slot oculto seguro livre (`apps.sh list-slots`: `709724`, `696684`,
`696832`, `55545`...). O `apps.sh` do Miragem precisa da correção
`SDKLauncherSupported=1`/restore `rawstr` para app SDK em slot de
tema/screensaver (já no repo principal). **Cuidado:** o restore completo mexe
em mounts de `/etc/hosts` e já coincidiu com reboot durante a validação; use em
janela de manutenção e mantenha o Miragem à mão. Para testar só o LinkDB sem
tocar hosts/firewall use os comandos internos seguros `linkdb-apply` /
`linkdb-restore` / `linkdb-status`.

Remoção: o `tools/apps.sh remove privacy` (repo teogabrielofc/miragem 1.2.8+) chama o hook seguro
`privacy.sh linkdb-restore` (script persistido em
`/nvram/miragem/privacy/privacy.sh` ou extraído de `data/privacy.sh` do ZIP)
antes de apagar meta/pacote, restaurando o LinkDB real+overlay. O hook **não**
desmonta `/etc/hosts`/overlay; o botão **Desativar e restaurar** continua
sendo o fluxo completo. Para remover o slot original:

```sh
ROKU_HOST=192.168.1.100 bash tools/apps.sh remove privacy
```

Detalhes completos (domínios/evidências, mecanismo do alias, limitações,
riscos e testes): [`docs/PRIVACY.md`](docs/PRIVACY.md).

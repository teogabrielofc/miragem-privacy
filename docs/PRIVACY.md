# Miragem Privacy — “Dumb TV” (bloqueio de ACR, telemetria, anúncios, voz e updates automáticos)

> **DEPRECATED / DESCONTINUADO (2026-12-24):** o Miragem Privacy agora é o
> **ELF nativo `miragem-privacy` integrado ao app Miragem**
> ([`teogabrielofc/miragem`](https://github.com/teogabrielofc/miragem)), com
> config `/nvram/miragem/autostart.conf`, execução no boot após
> root+superroot, toggle em Ajustes e `GET/POST /api/privacy`. Este
> repositório e este documento ficam congelados/arquivados como referência
> histórica da versão 1.0.2/app separado; não instale mais o app antigo em
> instalações novas.

**Status (2026-12-22):** app **Miragem Privacy 1.0.2** (Roku `major.minor.build`
= `1.0.2`) neste repositório self-contained (`teogabrielofc/miragem-privacy`),
BrightScript/SceneGraph puro + agente root `privacy.sh`. Release:
<https://github.com/teogabrielofc/miragem-privacy/releases/tag/v1.0.2>.
Validado ao vivo na TV H536X/Philco PTV24G5YR2CP (Roku OS **15.0.4.5537**,
ARMv7, root+superroot de sessão), sem flash/MTD/U-Boot, sem atualização de
firmware e sem reboot proposital.

- Pacote: `dist/miragem-privacy.zip` — **339.865 B**, md5
  `8da7fbccab5254f98c8d0b543b83d425`, SHA-256
  `9750563443ffd85401a05bd98fcd0c99398e72790bba78ca20879bcac4beb469`.
- Agente root embutido em `data/privacy.sh` (fonte: `privacy.sh` da raiz,
  md5 `7cf98ea412d4b3f693e72112ffaa0ccf`).
- Slot usado na TV de validação: `709724` (screensaver oculto “Passeio de verão
  no parque”, oculto/seguro; `remove` restaura o original). Outros slots ocultos
  seguros livres: `696684`, `696832`, `55545`.
- **Mudança principal da 1.0.2:** as 11 chaves do **LinkDB agora são gravadas
  no arquivo real do NVRAM** (`/nvram/system.conf.db`, yaffs
  `/dev/mtdblock3`) e continuam aplicadas após reboot, sem desmontar o overlay
  do `apps.sh`. Firewall e hosts/DNS continuam de sessão/RAM.

> **Atualização 2026-12-24 — hotfix pós-1.0.2 para Roku OS 15.3.4 (build
> 2402), sem bump/tag/release:** o `privacy.sh` da raiz foi corrigido para
> detectar capacidades do kernel e degradar com segurança (IPv4
> `sinkhole_only` quando `xt_string`/`REJECT` não existem, IPv6 pulado quando
> `ip6_tables` não existe, LinkDB direto quando não há overlay). Arquivo:
> **28.253 B**, md5 **`083f84e817d131235b43662eb94db944`**. O
> `dist/miragem-privacy.zip` 1.0.2 publicado continua **inalterado** (embute o
> agente 1.0.2 antigo, md5 `7cf98ea4...`); o script corrigido foi aplicado à
> TV 15.3.4 em `192.168.18.76` e precisa entrar em uma **nova release** para
> ser embutido no pacote/app. O app 1.0.1 instalado nessa TV envia o script
> embutido no pacote ao `/api/tweaks/run`; o botão do app só usará o agente
> corrigido depois de atualizar o app (sem rebuild/reboot feitos nesta rodada).

Este app **não bloqueia todo o tráfego**. Ele bloqueia coleta/ACR/telemetria/
anúncios/voz/atualização automática do Roku OS e mantém apps de streaming,
Loja, casting local, ECP, manager, SSH/shell e a rede local funcionando.

## 1. Como funciona

### 1.1 App Roku

- `source/main.brs` + `components/PrivacyScene.*`: SceneGraph com UI PT/EN/ES
  (locale automático via `roDeviceInfo.GetCurrentLocale`), estado da proteção,
  métricas (firewall/DNS/LinkDB/root), botão **Ativar proteção** /
  **Desativar e restaurar**, **Atualizar status** (Replay também atualiza) e
  painel do que bloqueia / do que continua funcionando.
- `components/PrivacyTask.*`: Task HTTP assíncrona que chama o manager local
  `POST http://127.0.0.1:8090/api/tweaks/run` (endpoint root já existente do
  `miragemd`) com o script `pkg:/data/privacy.sh` prefixado por
  `MODE=status|apply|restore` e codificado em base64 + URL-encode. A resposta
  é trocada por arquivos em `tmp:/` + campo booleano `done`.
- Ao abrir: `status`; se a preferência for `auto`/`on` e a proteção não
  estiver ativa, chama `apply` automaticamente. Se for `off`, mostra
  “Proteção desativada” sem reaplicar.
- Não usa binário nativo, não altera DRM/Widevine, não grava em MTD/flash.

### 1.2 Acesso ao LinkDB real sem desmontar o overlay (bind alias)

O `tools/apps.sh` do app Miragem (1.2.7/1.2.8) monta um overlay de sessão: copia
`/nvram/system.conf.db` para `/tmp/miragem/apps/system.conf.db` e faz
`mount --bind` sobre `/nvram/system.conf.db` (espelhado no chroot do
`SdkLauncher`). Na TV validada `db_mode=overlay`. Escrever só em
`/nvram/system.conf.db` grava na cópia tmpfs e some no reboot.

Para alcançar o arquivo **real** sem desmontar o overlay global nem
`/etc/hosts`, o `privacy.sh` usa um bind alias **simples** de `/nvram`:

```sh
mkdir -p /tmp/miragem/privacy/nvram-real
mount --bind /nvram /tmp/miragem/privacy/nvram-real
# /tmp/miragem/privacy/nvram-real/system.conf.db = arquivo yaffs real
```

Um `mount --bind` simples **não propaga submounts** de `/nvram`: o bind filho
`/nvram/system.conf.db` (overlay tmpfs) não aparece no alias, então o caminho
do alias resolve para o arquivo yaffs original do diretório `/nvram`.
Evidência na TV (ver §5): o overlay tinha `dev=0:15`, inode 32609 e md5
`312128f5...`; o alias mostrou `dev=31:3` (`7939`, yaffs `/dev/mtdblock3`),
inode 514 e os valores **originais** do LinkDB (ACR/Enabled vazio,
AdIdTrackingDisabled=false, HbbTVDoNotTrack vazio, Bluetooth/AutoUpdate=true),
enquanto o overlay já estava com os flags aplicados pela 1.0.1.

O `privacy.sh`:
- primeiro verifica em `/proc/self/mountinfo` se existe um mount overlay
  próprio em `/nvram/system.conf.db` (`linkdb_overlay_present`). **Se não
  existe** (caso da 15.3.4 build 2402 validada, sem overlay ativo),
  `REAL_DB=$LINKDB` e opera direto em `/nvram/system.conf.db` (arquivo yaffs
  real), sem alias;
- só quando há overlay monta o alias e usa
  `$REAL_MNT/system.conf.db` como DB real, validando via `/proc/self/mountinfo`
  que o alias é `yaffs` de `/dev/mtdblock3`;
- desmonta **somente** esse alias temporário
  (`umount /tmp/miragem/privacy/nvram-real`) num `trap EXIT INT TERM HUP`;
- nunca desmonta `/nvram/system.conf.db`, `/etc/hosts` ou
  `/var/run/dnsmasq/etc/hosts`.

**Por que o LinkDB aparecia 10/11 na 15.3.4:** sem overlay, o alias era
desnecessário e `linkdbedit` operando pelo caminho do alias e pelo caminho
canônico `/nvram/system.conf.db` (mesmo inode, locks `.gctmp` derivados do
caminho em `/tmp/lock...` e cache de leitura) mostrou visões divergentes: a
cópia real/overlay recebia a escrita por um caminho e a leitura pelo caminho
usado no status via o valor antigo (`Bluetooth/AutoUpdate=true`), gerando
`matched=10/11`, `overlay_ok=false`, `real_ok=false`. A correção usa o
caminho direto quando não há overlay; o backup original
(`/nvram/miragem/privacy/backup/linkdb.tsv`, 11 linhas) foi preservado e a
validação final ficou 11/11 nos dois caminhos (`persisted=true`).

### 1.3 Agente root (`privacy.sh`)

1. **DNS/hosts locais (sessão/RAM)**
   - Gera `/tmp/miragem/privacy/hosts` (tmpfs) com `localhost/loopback` +
     os 16 domínios bloqueados apontando para `127.0.0.2` (A) e `::1` (AAAA).
   - Faz `mount --bind` do arquivo sobre `/etc/hosts` e sobre
     `/var/run/dnsmasq/etc/hosts`, empilhando sobre o mount original (ro
     squashfs) sem editá-lo; envia `SIGHUP` ao `dnsmasq`.
   - No restore, desmonta somente os mounts cujo topo é o nosso tmpfs
     `/miragem/privacy/hosts` e reenvia `SIGHUP`.
2. **Firewall (sessão/RAM; iptables/ip6tables legados do kernel)**
   - Cadeias próprias `MIRAGEM_PRIVACY` (IPv4) e `MIRAGEM_PRIVACY6` (IPv6) em
     `OUTPUT` (jump idempotente; `apply` sempre faz flush/recria a cadeia,
     consertando cadeia parcial).
   - Libera (RETURN) loopback, `10/8`, `172.16/12`, `192.168/16`,
     `169.254/16`, multicast/link-local (`224/4`, `ff00::/8`, etc.) e rejeita
     rapidamente o sinkhole `127.0.0.2`.
   - **Modo completo (ex.: 15.0.4):** com `-m string --algo bm` e target
     `REJECT` disponíveis, rejeita payloads contendo os padrões de hostname em
     TCP 80/443 e QUIC UDP 443 (`REJECT --reject-with tcp-reset` /
     `icmp-port-unreachable` / `icmp6-port-unreachable`): 72 regras (36 v4 +
     36 v6) para os 10 padrões, em IPv4 e IPv6.
   - **Capacidades e degradação segura (15.3.4 build 2402):** antes de montar
     as regras o script testa `iptables -t filter -L`, adiciona uma regra
     probe com `-m string` e uma com `-j REJECT` na cadeia (e limpa em
     seguida). Se `REJECT` não existir, usa `DROP`; se `xt_string` não existir,
     IPv4 entra em **`sinkhole_only`** (RETURN da allowlist + `DROP`/`REJECT`
     de `127.0.0.2`, 8 regras, sem SNI/QUIC) e IPv6 é pulado; se
     `ip6tables`/tabela IPv6 não existir, IPv6 é pulado sem falhar o `apply`.
     Evidência na 15.3.4: `iptables v1.4.21`, `/proc/net/ip_tables_matches` só
     `mac/conntrack/icmp/udplite/udp/tcp`; regra `-m string`/`-m u32`/`-m
     bpf`/`-m multiport` falha com `No chain/target/match by that name`;
     `-j REJECT`/`LOG`/`MARK` falham igualmente; `-j DROP` funciona;
     `ip6tables` falha com `modprobe ip6_tables not found`/`Table does not
     exist` (`/proc/net/ip_tables_names` só `nat`/`filter`).
3. **LinkDB (PERSISTENTE no NVRAM real + cópia overlay da sessão)**
   - Em 15.3.4 sem overlay, grava direto em `/nvram/system.conf.db` (yaffs
     real); com overlay, grava no DB real via bind alias **e** na cópia
     overlay `/nvram/system.conf.db`. Chaves oficiais (whitelist
     `/etc/system.conf.whitelist`):
     | Chave | Valor aplicado | Efeito pretendido |
     |---|---|---|
     | `ACR/Enabled` | `false` | desliga ACR |
     | `ACR/Authorize` | `false` | não autoriza ACR |
     | `ACR/AutoSuggestEnabled` | `false` | sem auto-sugestão baseada em ACR |
     | `ACR/Backoff` | `false` | sem backoff de ACR |
     | `ACR/DAI/Enabled` | `false` | desliga ACR/DAI |
     | `ACR/DAI/Authorize` | `false` | não autoriza ACR/DAI |
     | `AdIdTrackingDisabled` | `true` | limita rastreio por AdID |
     | `IsOptOutVoice` | `true` | opt-out de voz |
     | `HbbTVDoNotTrack` | `true` | sinal DNT HbbTV |
     | `Bluetooth/AutoUpdate` | `false` | sem auto-update Bluetooth |
     | `Bluetooth/AuxDataAutoUpdate` | `false` | sem auto-update auxiliar BT |
   - **Apply:** se o backup ainda não existe, lê os originais das 11 chaves do
     **LinkDB real** (via alias) e grava em
     `/nvram/miragem/privacy/backup/linkdb.tsv`; backup existente é validado
     (11 chaves, 1 linha por chave) e **preservado** (nunca sobrescrito com
     valores já alterados). Se o backup existente estiver inválido, o apply é
     abortado sem alterar chaves. Grava cada chave no **DB real** com
     `/bin/linkdbedit "$REAL_DB" -s ...`, confere com `-g`, e também na cópia
     `/nvram/system.conf.db` (overlay) para a sessão atual; se o DB real não
     puder ser acessado/escrito, o apply retorna erro/`applied=false`
     (`linkdb.real_ok=false`, `persisted=false`) e loga no
     `/tmp/miragem/privacy/privacy.log`.
   - **Restore:** para cada chave do TSV usa `-s` (valor original não vazio)
     ou `-u` (original ausente/vazio) no DB real **e** no overlay, conferindo
     com `-g`; só remove `linkdb.tsv` se tudo restaurou nos dois. Repetir
     restore sem backup é no-op idempotente (rc 0).
   - **Status:** `linkdb.ok` exige overlay **e** real completos;
     `linkdb.matched/total` = chaves que conferem nos dois; campos extras
     `overlay_ok`, `real_ok`, `persisted` (= real completo), `overlay_matched`,
     `real_matched`, `real_access`. O parser do app (`ok/matched/total`)
     continua compatível. `applied` só é `true` com firewall IPv4 presente
     (cadeia com regras, mesmo em `sinkhole_only`), hosts sistema+dnsmasq,
     dnsmasq vivo e `linkdb.ok`; IPv6 indisponível não bloqueia `applied`.
   - **Status honesto de capacidades (15.3.4):** o JSON ganhou
     `limited` (bool), `limitations` (lista, ex.:
     `["firewall_payload_unavailable","ipv6_unavailable"]`) e
     `firewall.mode` (`payload`/`sinkhole_only`/`inactive`), `payload`,
     `target` (`reject`/`drop`/`none`), `v4_supported`, `v6_supported`. O
     `state` continua `active` quando `applied=true` (hosts/DNS/LinkDB e
     firewall IPv4 sinkhole estão ativos), mas `limited=true` e os campos de
     firewall deixam explícita a ausência de bloqueio SNI/QUIC e/ou IPv6.
     Sem firewall IPv4 (cadeia ausente/vazia) `applied=false`/`partial`.
   - **Persistência do agente:** `apply`/`restore`/`linkdb-*` copiam o script
     em execução para `/nvram/miragem/privacy/privacy.sh` (para o hook de
     remoção do `apps.sh`).
4. **Estado/preferência**: `/nvram/miragem/privacy/enabled`
   (`1` = ativa, `0` = desativada pelo usuário, ausente = `auto`).
5. **Comandos internos seguros** (para validar só o LinkDB sem tocar
   hosts/firewall/enabled):
   `sh privacy.sh linkdb-apply | linkdb-restore | linkdb-status`.
   `linkdb-restore` restaura real+overlay a partir do TSV e remove o backup;
   `linkdb-apply` reaplica real+overlay (e recria o backup se ausente).

### 1.4 Remoção/desinstalação

- `tools/apps.sh remove privacy` (repo principal) chama um hook seguro antes
  de apagar meta/pacote: usa `/nvram/miragem/privacy/privacy.sh` (ou extrai
  `data/privacy.sh` do ZIP persistido) e executa `linkdb-restore`, devolvendo
  o LinkDB real+overlay ao original sem desmontar `/etc/hosts` nem o overlay.
  O hook só atua se o backup `linkdb.tsv` existir.
- O botão **Desativar e restaurar** continua fazendo o restore completo
  (firewall + hosts + DNS + LinkDB real/overlay + preferência `0`).
- A cópia persistida `privacy.sh` é atualizada automaticamente ao aplicar;
  com app 1.0.1 antigo (sem `linkdb-restore`), desative/restaure antes de
  remover ou atualize para 1.0.2.

## 2. Domínios bloqueados — evidência vs. inferência

| Domínio/padrão | Categoria | Evidência nesta TV/build |
|---|---|---|
| `logs.roku.com` | logs/telemetria | `/etc/init.d/S68rclogd`, `/bin/rclogd`, `/etc/CurlPolicy.json` |
| `liberty.logs.roku.com` | logs/telemetria | argumento do processo `rclogd` em `/etc/init.d/S68rclogd` |
| `scribe.logs.roku.com` | logs/telemetria | string em `/bin/rclogd` e lista de `/etc/CurlPolicy.json` |
| `sw-update.cs.roku.com` | atualização de OS | string em `/bin/Application` e `/bin/SdkLauncher` |
| `update.roku.com` | atualização (legado/defensivo) | não encontrado em strings desta build; mantido por ser host histórico de update |
| `component-cdn.cs.roku.com` | atualização de componentes/remotes | `/nvram/ServiceConfig.json`, `/nvram/config_service/*.json`, URLs no LinkDB |
| `lat-services.api.data.roku.com` | analytics/dados | URL em `/bin/Application` |
| `i.ads.roku.com` | anúncios | URL em `/bin/Application` |
| `identity.ads.roku.com` | anúncios/AdID | URLs em `/bin/Application` |
| `liberty.cores.roku.com` | upload/analytics | URL `/cgi-bin/st` em `/bin/Application` |
| `giga.cores.roku.com` | upload/analytics | URL em `/bin/Application` |
| `voice.roku.com` | voz/áudio | string em `/bin/Application` |
| `voice-service.voice.roku.com` | voz/áudio | strings em `/bin/Application` e `/nvram/ServiceConfig.json` |
| `hints.voice.roku.com` | voz/áudio | string em `/bin/Application` e `ServiceConfig.json` |
| `wakeword4.cti.roku.com` | wakeword/áudio | URL em `/bin/Application` |
| `samples.voice.cti.roku.com` | voz/áudio | string em `/bin/Application` |

**Mantidos permitidos** (apps/Loja/Home/casting): `api.roku.com`,
`channels.roku.com`, `device.roku.com`, `device-group.roku.com`,
`keysvc.cs.roku.com`, `captive.roku.com`, `image.roku.com`,
`images.sr.roku.com`, `assets.sr.roku.com`, `search.roku.com`,
`www.roku.com`, `cloudservices.roku.com`, `roku-device-activate.web.roku.com`,
`tts.cti.roku.com`, `AirPlay/HomeKit/DIAL/SSDP/mDNS` locais, etc.

## 3. O que continua funcionando

Home/ECP 8060, manager 8090, SSH 22, shell 2222, Loja/manager Miragem, apps
de streaming (ex.: +SBT aberto via ECP em validação anterior), entrada
`tvinput.hdmi1` (Xbox), portas de casting locais (TCP 7000 AirPlay,
8080/8088/8089 DIAL/áreas Roku, UDP 5353 mDNS, UDP 1900 SSDP, 7250 AirPlay),
DNS/HTTPS para domínios permitidos e `rclogd`/`dnsmasq`/`mdnsd`/`airplayd`
vivos. DRM/Widevine não é tocado.

## 4. Instalar, usar, remover

Pré-requisitos: root+superroot ativos na TV (sessão) e manager `miragemd` em
`127.0.0.1:8090` (com `/api/tweaks/run`).

```sh
# build/teste local (self-contained, sem rede/TV):
python3 package.py
node --test tests/privacy-app.test.mjs
sh -n privacy.sh

# instalar via manager/Miragem Studio (upload do ZIP):
#  POST /api/store/package/privacy (binário do ZIP)
#  POST /api/apps/install/privacy?slot=709724
# ou, com o pacote e o tools/apps.sh do repo principal no PC:
ROKU_HOST=192.168.1.100 bash tools/apps.sh install privacy 709724

# abrir: ECP /launch/709724 (ou tile “Miragem Privacy” na Home/aba Loja)
# desativar/restaurar completo: botão “Desativar e restaurar” (OK)
# testar só LinkDB sem tocar hosts/firewall (root via SSH):
sh /tmp/miragem/privacy.sh linkdb-apply
sh /tmp/miragem/privacy.sh linkdb-status
sh /tmp/miragem/privacy.sh linkdb-restore
# remover o app (restaura slot/tema original + hook LinkDB real):
curl -X POST http://192.168.1.100:8090/api/apps/remove/privacy
```

**Após reboot:** o **LinkDB real permanece aplicado** (não precisa reabrir o
app para o LinkDB). root/superroot/manager/SSH, firewall e hosts/DNS são de
sessão: abra o **Miragem**, aplique root+superroot e abra o **Miragem
Privacy** (`enabled=1`) para reaplicar firewall/hosts/DNS; `apply` também
confere/reaplica o LinkDB real+overlay de forma idempotente. O
`after_root.sh`/`apps.sh reapply` do app Miragem reinstala o app no slot
registrado, mas não aplica o firewall sozinho.

## 5. Validação ao vivo na TV (2026-12-22, sem reboot)

Backup read-only local em `/tmp/opencode/bug-privacy-persist/` (dumps dos DBs
overlay/real, TSV, enabled, mountinfo, logs). Testes feitos com os comandos
internos seguros (`linkdb-apply`/`linkdb-restore`), sem desmontar
`/nvram/system.conf.db` nem `/etc/hosts`:

1. **Alias real:** bind simples de `/nvram` em
   `/tmp/miragem/privacy/nvram-real` mostrou yaffs `dev=31:3`, inode 514
   (vs overlay tmpfs `dev=0:15`, inode 32609), com as 11 chaves originais
   (`ACR/Enabled` vazio, `AdIdTrackingDisabled=false`, `HbbTVDoNotTrack`
   vazio, `Bluetooth/AutoUpdate=true`, ...). Ao desmontar o alias, os mounts
   overlay/hosts permaneceram intactos.
2. **`linkdb-apply` #1:** rc 0, `applied=true`, `state=active`,
   `linkdb.ok=true`, `matched=11/11`, `overlay_ok=true`, `real_ok=true`,
   `persisted=true`, `real_access=true`; firewall 72 regras, hosts/dns
   ativos. Backup `linkdb.tsv` preservado (md5 `f32e56b5...`), script
   persistido em `/nvram/miragem/privacy/privacy.sh` (md5 `7cf98ea4...`).
3. **Persistência real sem reboot:** após novo `mount --bind` do alias, o
   arquivo real exibia as 11 chaves aplicadas (inclusive
   `ACR/Enabled=false`, `AdIdTrackingDisabled=true`, `HbbTVDoNotTrack=true`,
   `Bluetooth/AutoUpdate=false`); o overlay também 11/11. `status` indicou
   `persisted=true`. Confirmado que não ficou alias remanescente em
   `/proc/self/mountinfo` (contagem 0).
4. **Idempotência do apply:** `linkdb-apply` #2 rc 0, backup com mesmo
   md5/11 linhas e script persistido com mesmo md5; nenhuma duplicação.
5. **`linkdb-restore` #1:** rc 0; real e overlay voltaram exatamente aos
   originais (`ACR/Enabled` vazio, `AdIdTrackingDisabled=false`,
   `HbbTVDoNotTrack` vazio, `Bluetooth/AutoUpdate=true`,
   `Bluetooth/AuxDataAutoUpdate=true`, etc.); `linkdb.tsv` removido;
   `enabled` continuou `1`; firewall/hosts/DNS seguiram ativos; status
   `applied=false`, `state=partial`, `linkdb.ok=false`,
   `persisted=false`, `matched=5/11` (5 chaves originais coincidem com o
   valor aplicado). `linkdb-restore` #2 sem backup: rc 0, no-op idempotente.
6. **`linkdb-apply` #3 (reaplicação final):** rc 0; backup recriado a partir
   do real com conteúdo idêntico ao original (`f32e56b5...`,
   `cmp` igual); real+overlay 11/11; `applied=true`, `state=active`,
   `persisted=true`; `enabled=1`.
7. **Estado final TV:** root/superroot ativos (`chroot_findtask=0`,
   `grsec_lock=0`), Doom em `696778` e Privacy 1.0.1 em `709724` intactos
   (app 1.0.2 não foi instalado na TV nesta validação; Commander publica),
   proteção ativa (firewall IPv4+IPv6, hosts/DNS, LinkDB real+overlay),
   sem reboot (uptime seguiu crescendo), sem alias remanescente
   (`grep -c " nvram-real " /proc/self/mountinfo` = 0). Uma rechecagem
   atrasada (20:32:17, ~6 min após o apply final) confirmou as 11 chaves
   iguais em overlay e real, `applied=true`, `state=active`,
   `linkdb.ok=true`, `matched=11/11`, `persisted=true`.
   Nota: outros daemons da TV reescrevem o `/nvram/system.conf.db` real
   periodicamente; num momento transitório o `Bluetooth/AuxDataAutoUpdate`
   oscilou (um flush concorrente chegou a reverter para `true`), sendo
   corrigido por reaplicação idempotente e permanecendo `false` na
   rechecagem final (o `linkdb-apply`/`apply` reaplica e confere).

## 6. Limitações e riscos

- **Roku OS 15.3.4 build 2402 (kernel 4.9.118):** o kernel não oferece os
  matches `xt_string`/`u32`/`bpf`/`multiport` nem o target `REJECT`, e
  `ip6tables` não tem tabela IPv6. O firewall IPv4 fica em modo
  **`sinkhole_only`** (8 regras: 7 `RETURN` + `DROP 127.0.0.2/32`), sem
  bloqueio por SNI/Host/QUIC; IPv6 não é filtrado. A proteção efetiva nessa
  build vem de **hosts/DNS sinkhole** (16 domínios → `127.0.0.2`/`::1`) +
  **LinkDB persistente** (11/11) + firewall sinkhole. O status expõe
  `limited=true`, `limitations=["firewall_payload_unavailable","ipv6_unavailable"]`,
  `firewall.mode="sinkhole_only"`, `firewall.payload=false`,
  `firewall.v6_supported=false`. Apps que usem DoH/DoT/IP fixo ou domínios
  novos fora da lista não são contidos nessa build.
- **App instalado 1.0.1 vs. script persistido:** nesta rodada a TV ficou com
  Privacy 1.0.1 instalado (sem bump/rebuild), `enabled=1`, script persistido
  corrigido em `/nvram/miragem/privacy/privacy.sh` (md5 `083f84e8...`) e
  estado aplicado; porém o botão do app envia o `data/privacy.sh` embutido no
  pacote antigo, então uma **nova release** (com o `privacy.sh` corrigido no
  ZIP) é necessária para que o app use o fallback 15.3.4 ao reaplicar/restaurar
  pela UI. O hook de remoção usa o script persistido.
- **Persistência:** o **LinkDB** persiste no NVRAM real (yaffs). Firewall,
  hosts/DNS, dnsmasq e root+superroot são de **sessão/RAM** e resetam no
  reboot; o app reaplica firewall/hosts ao abrir. Não foi possível confirmar
  fisicamente o pós-reboot real nesta validação porque reboot foi proibido;
  a permanência foi validada lendo o arquivo yaffs real por um bind alias
  novo após desmontar/remontar o alias.
- **Nada de firmware/MTD:** não há flash/MTD write, `flashcp`, `ubiformat`,
  `reboot` ou update de firmware; `/dev/mtdblock3` é apenas verificado no
  mountinfo para confirmar que o alias é o yaffs real.
- **Dependência do root local:** o app usa o endpoint root já existente do
  manager (`POST /api/tweaks/run`, sem autenticação, escutando em
  `0.0.0.0:8090`). Recomenda-se rede confiável.
- **DNS vs. SNI:** hosts/dnsmasq cobrem resoluções normais; apps com DoH/DoT/
  IP fixo só são contidos se o SNI/Host/QUIC em texto claro contiver um dos
  padrões. ESNI/ECH, IP literal ou domínio novo não listado não são
  bloqueados.
- **Atualizações/apps:** bloquear `update.roku.com`/`component-cdn` pode
  impedir também atualização manual de firmware/remotes; apps que usem
  `logs.roku.com` para telemetria própria deixam de enviar logs.
- **LinkDB:** os flags oficiais foram aplicados/restaurados e lidos por
  `linkdbedit` (real+overlay); não foi feita validação visual em Settings >
  Privacy nem medição de tráfego ACR em tempo real.
- **Casting:** foram verificados listeners locais em validação anterior; não
  foi feito teste físico de espelhamento AirPlay/HomeKit com iPhone real.
- **Slot oculto/remoção:** o app ocupa um slot oculto seguro
  (`709724`). O hook de remoção do `apps.sh` restaura o LinkDB real/overlay
  via `linkdb-restore` sem desmontar hosts/overlay; não foi executado
  `apps.sh remove privacy` ao vivo nesta rodada para não remover o app em uso
  (validação somente estática/`sh -n`). O restore completo (`privacy.sh
  restore`) mexe em mounts de `/etc/hosts` e já coincidiu com reboot em
  validação anterior; prefira janela de manutenção.
- **Reboots históricos:** durante a validação da 1.0.1 a TV reiniciou
  inesperadamente 2x (uma durante restore, outra em tentativa de re-root);
  não foram reproduzidos após recuperação.

## 6.1 Validação ao vivo na TV 15.3.4 build 2402 (2026-12-23/24, sem reboot)

TV H536X `192.168.18.76`, OS `15.3.4` build `2402`, kernel 4.9.118
`DDG.34E02402A_@20260822_18:59`, root/superroot ativos (`grsec 0 0`), root
persistente V2 intacto (`ENABLED`, `attempts=0`), manager/SSH ativos, sem
reboot/flash/MTD.

1. **Diagnóstico:** `iptables -m string`/`u32`/`bpf`/`multiport` e `-j REJECT`
   falham (`No chain/target/match by that name`); `-j DROP` e
   `state/conntrack/tcp/udp/icmp/mac` funcionam; `ip6tables -L` falha
   (`ip6_tables`/`Table does not exist`), `/proc/net/ip_tables_matches` só tem
   `mac/conntrack/icmp/udplite/udp/tcp`.
2. **LinkDB:** sem overlay em `/nvram/system.conf.db`; o modo direto corrigiu
   a divergência de leitura do alias; `apply` gravou/confirmou as 11 chaves
   (incluindo `Bluetooth/AutoUpdate=false`), preservando o backup
   `linkdb.tsv` (11 linhas, md5 `db0f15a4...`). `linkdb.ok=true`,
   `matched=11/11`, `overlay_ok=true`, `real_ok=true`, `persisted=true`,
   `real_access=true`.
3. **`apply` #1/#2 (idempotente):** rc 0; `applied=true`, `state=active`,
   `pref=on`, `enabled=1`, `meta enabled=1`; IPv4 `MIRAGEM_PRIVACY` com 8
   regras (`sinkhole_only`, `target=drop`), jump em `OUTPUT` = 1, IPv6 pulado
   (`v6_supported=false`); hosts sistema e dnsmasq com 32 entradas
   (`16 domínios × 2`), dnsmasq vivo; backup e script persistido sem mudança
   entre reaplicações, sem aliases remanescentes (`nvram-real` = 0).
4. **Status final:** `{"ok":true,"applied":true,"pref":"on","state":"active",
   "superroot":true,"limited":true,"limitations":["firewall_payload_unavailable",
   "ipv6_unavailable"],"firewall":{"v4":true,"v6":false,"rules":8,"hits":0,
   "mode":"sinkhole_only","payload":false,"target":"drop","v4_supported":true,
   "v6_supported":false},"dns":{"system_hosts":true,"dnsmasq_hosts":true,
   "dnsmasq":true},"linkdb":{"ok":true,"matched":11,"total":11,
   "overlay_ok":true,"real_ok":true,"persisted":true,"overlay_matched":11,
   "real_matched":11,"real_access":true},"counts":{"domains":16,"patterns":10}}`
   (domínios omitidos aqui).
5. **Testes locais:** `sh -n privacy.sh` ok; `node --test
   tests/privacy-app.test.mjs` 4/4 ok; ZIP 1.0.2 publicado inalterado
   (`339.865 B`, md5 `8da7fbcc...`, data/privacy.sh md5 `7cf98ea4...`).

## 7. Arquivos

- `manifest`, `source/main.brs`, `components/PrivacyScene.*`,
  `components/PrivacyTask.*` — app Roku.
- `images/`, `make_assets.py`, `screenshots/` — assets/UI.
- `package.py` — empacota `dist/miragem-privacy.zip` com `privacy.sh` em
  `data/privacy.sh` (self-contained).
- `privacy.sh` — agente root (fonte do `data/privacy.sh`; hotfix 15.3.4
  pós-1.0.2: 28.253 B, md5 `083f84e817d131235b43662eb94db944`, pendente de
  nova release para entrar no pacote).
- `docs/PRIVACY.md` — este documento.
- `tests/privacy-app.test.mjs` — testes leves (mecanismo real, zip/hash).
- `dist/miragem-privacy.zip` — artefato 1.0.2 (`339.865 B`, md5
  `8da7fbccab5254f98c8d0b543b83d425`).

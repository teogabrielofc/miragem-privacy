import test from 'node:test';
import assert from 'node:assert/strict';
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import { spawnSync } from 'node:child_process';
import { fileURLToPath } from 'node:url';

const REPO = path.resolve(path.dirname(fileURLToPath(import.meta.url)), '..');
const read = (p) => fs.readFileSync(path.join(REPO, p), 'utf8');
const exists = (p) => fs.existsSync(path.join(REPO, p));

test('Miragem Privacy 1.0.2: app BrightScript/SceneGraph com agente root e i18n PT/EN/ES', () => {
  for (const f of [
    'manifest',
    'source/main.brs',
    'components/PrivacyScene.xml',
    'components/PrivacyScene.brs',
    'components/PrivacyTask.xml',
    'components/PrivacyTask.brs',
    'make_assets.py',
    'package.py',
    'privacy.sh',
    'README.md',
    'docs/PRIVACY.md',
  ]) {
    assert.ok(exists(f), `arquivo ausente: ${f}`);
  }
  const manifest = read('manifest');
  assert.match(manifest, /^title=Miragem Privacy$/m);
  assert.match(manifest, /^major_version=1$/m);
  assert.match(manifest, /^minor_version=0$/m);
  assert.match(manifest, /^build_version=2$/m);
  assert.match(manifest, /^ui_resolutions=fhd,hd$/m);
  const scene = read('components/PrivacyScene.brs');
  for (const k of ['pt:', 'en:', 'es:']) assert.ok(scene.includes(k), `i18n ${k}`);
  assert.ok(scene.includes('/api/tweaks/run'));
  assert.ok(scene.includes('GetCurrentLocale'));
  assert.ok(scene.includes('startAction("apply")'));
  assert.ok(scene.includes('startAction("restore")'));
  assert.ok(scene.includes('m.appVersion = "1.0.2"'));
  assert.ok(scene.includes('Miragem Privacy 1.0.2'));
  assert.ok(scene.includes('LinkDB persistido'));
  assert.ok(scene.includes('LinkDB persisted'));
  assert.ok(scene.includes('LinkDB persistente'));
  assert.ok(!scene.includes('Miragem Privacy 1.0.1'));
  const task = read('components/PrivacyTask.brs');
  assert.ok(task.includes('AsyncPostFromString'));
  assert.ok(task.includes('privacy-resp-body.txt'));
  assert.ok(!task.includes('tmp:/privacy-debug.txt'));
});

test('privacy.sh: LinkDB persistente no NVRAM real via bind alias /nvram, backup/restore e firewall/hosts de sessao', () => {
  const sh = read('privacy.sh');
  for (const d of [
    'logs.roku.com', 'liberty.logs.roku.com', 'scribe.logs.roku.com',
    'sw-update.cs.roku.com', 'update.roku.com', 'component-cdn.cs.roku.com',
    'lat-services.api.data.roku.com', 'i.ads.roku.com', 'identity.ads.roku.com',
    'liberty.cores.roku.com', 'giga.cores.roku.com', 'voice.roku.com',
    'voice-service.voice.roku.com', 'hints.voice.roku.com',
    'wakeword4.cti.roku.com', 'samples.voice.cti.roku.com',
  ]) assert.ok(sh.includes(d), `dominio ausente: ${d}`);
  for (const k of [
    'ACR/Enabled=false', 'ACR/Authorize=false', 'ACR/AutoSuggestEnabled=false',
    'ACR/Backoff=false', 'ACR/DAI/Enabled=false', 'ACR/DAI/Authorize=false',
    'AdIdTrackingDisabled=true', 'IsOptOutVoice=true', 'HbbTVDoNotTrack=true',
    'Bluetooth/AutoUpdate=false', 'Bluetooth/AuxDataAutoUpdate=false',
  ]) assert.ok(sh.includes(k), `chave LinkDB ausente: ${k}`);
  assert.ok(sh.includes('MIRAGEM_PRIVACY'));
  assert.ok(sh.includes('MIRAGEM_PRIVACY6'));
  assert.ok(sh.includes('mount --bind "$src" "$dst"'));
  assert.ok(sh.includes('bind_file "$RUN_HOSTS" "$SYS_HOSTS"'));
  assert.ok(sh.includes('kill -HUP'));
  assert.ok(sh.includes('/nvram/miragem/privacy'));
  assert.ok(sh.includes('linkdb.tsv'));
  // firewall completo (15.0.4) preservado + fallback seguro (15.3.4)
  assert.ok(sh.includes('fw_add_rule'));
  assert.ok(sh.includes('-j REJECT --reject-with "$rw"'));
  assert.ok(sh.includes('-j DROP'));
  assert.ok(sh.includes('-m string --algo bm --string "$pat"'));
  assert.ok(sh.includes('--reject-with'));
  assert.ok(sh.includes('REJECT'));
  assert.ok(sh.includes('icmp6-port-unreachable'));
  assert.ok(sh.includes('ipt_family_supported'));
  assert.ok(sh.includes('ipt_has_string_rules'));
  assert.ok(sh.includes('sinkhole_only'));
  assert.ok(sh.includes('firewall_payload_unavailable'));
  assert.ok(sh.includes('v6_supported'));
  assert.ok(sh.includes('"limited":%s'));
  assert.ok(sh.includes('"limitations":'));
  assert.ok(sh.includes('ip6tables indisponivel'));
  assert.ok(sh.includes('usando DROP'));
  // LinkDB: opera direto quando nao ha overlay (15.3.4) e via alias se houver
  assert.ok(sh.includes('linkdb_overlay_present'));
  assert.ok(sh.includes('REAL_DB=$LINKDB'));
  // mecanismo real (yaffs) sem desmontar overlay/hosts
  assert.ok(sh.includes('REAL_MNT=$RUN_DIR/nvram-real'));
  assert.ok(sh.includes('mount --bind /nvram "$REAL_MNT"'));
  assert.ok(sh.includes('is_yaffs_alias'));
  assert.ok(sh.includes('real_db_begin'));
  assert.ok(sh.includes('real_db_end'));
  assert.ok(sh.includes("trap 'real_db_end' EXIT INT TERM HUP"));
  assert.ok(sh.includes('linkdb_set_in "$REAL_DB"'));
  assert.ok(sh.includes('linkdb_set_in "$LINKDB"'));
  assert.ok(sh.includes('linkdb_unset_in "$REAL_DB"'));
  assert.ok(sh.includes('linkdb_unset_in "$LINKDB"'));
  assert.ok(sh.includes('linkdb_backup_valid'));
  assert.ok(sh.includes('linkdb-apply'));
  assert.ok(sh.includes('linkdb-restore'));
  assert.ok(sh.includes('"persisted":%s'));
  assert.ok(sh.includes('"real_ok":%s'));
  assert.ok(sh.includes('PERSIST_SELF=$STATE_DIR/privacy.sh'));
  assert.ok(sh.includes('persist_self'));
  // nunca desmonta o overlay global nem hosts diretamente no alias
  assert.ok(!/umount[^\n]*\/nvram\/system\.conf\.db/.test(sh));
  assert.ok(!/umount[^\n]*\/etc\/hosts/.test(sh));
  // nunca executa comandos de flash/MTD/reboot (cita MTD apenas em comentario/leitura de mountinfo)
  assert.ok(!/\b(flashcp|nandwrite|ubiformat|mtd_debug|reboot|poweroff)\b/i.test(sh));
  const syn = spawnSync('sh', ['-n', path.join(REPO, 'privacy.sh')], { encoding: 'utf8' });
  assert.equal(syn.status, 0, `sh -n falhou: ${syn.stderr}`);
});

test('build self-contained: package.py nao depende do repo principal e embute privacy.sh', () => {
  const pkg = read('package.py');
  assert.ok(pkg.includes('os.path.join(HERE, "privacy.sh")'));
  assert.ok(pkg.includes('"data/privacy.sh"'));
  assert.ok(!pkg.includes('miragem-repo'));
  assert.ok(!pkg.includes('apps/miragem-privacy'));
  assert.ok(pkg.includes('manifest_version'));
  const docs = read('docs/PRIVACY.md');
  assert.ok(docs.includes('1.0.2'));
  assert.ok(docs.includes('bind alias'));
  assert.ok(docs.includes('/tmp/miragem/privacy/nvram-real'));
  assert.ok(docs.includes('linkdb.tsv'));
  assert.ok(docs.includes('firewall'));
  assert.ok(docs.includes('sessão/RAM'));
  assert.ok(docs.includes('apps.sh remove'));
});

test('artefato dist/miragem-privacy.zip 1.0.2 confere tamanho/md5/sha256 e conteudo', () => {
  const zipPath = path.join(REPO, 'dist/miragem-privacy.zip');
  assert.ok(fs.existsSync(zipPath), 'dist/miragem-privacy.zip ausente (rode python3 package.py)');
  const raw = fs.readFileSync(zipPath);
  assert.equal(raw.length, 339865);
  assert.equal(crypto.createHash('md5').update(raw).digest('hex'), '8da7fbccab5254f98c8d0b543b83d425');
  assert.equal(crypto.createHash('sha256').update(raw).digest('hex'), '9750563443ffd85401a05bd98fcd0c99398e72790bba78ca20879bcac4beb469');
  const py = spawnSync('python3', ['-c', `
import hashlib, json, sys, zipfile
z = zipfile.ZipFile(sys.argv[1])
names = z.namelist()
print(json.dumps({
  "names": names,
  "manifest": z.read("manifest").decode(),
  "script_md5": hashlib.md5(z.read("data/privacy.sh")).hexdigest(),
}))
`, zipPath], { encoding: 'utf8' });
  assert.equal(py.status, 0, `leitura do zip falhou: ${py.stderr}`);
  const info = JSON.parse(py.stdout);
  for (const n of ['manifest', 'source/main.brs', 'components/PrivacyScene.brs',
    'components/PrivacyTask.brs', 'images/icon_focus_fhd.png', 'data/privacy.sh']) {
    assert.ok(info.names.includes(n), `entrada ausente no zip: ${n}`);
  }
  assert.match(info.manifest, /^build_version=2$/m);
  assert.match(info.manifest, /^major_version=1$/m);
  assert.match(info.manifest, /^minor_version=0$/m);
  // dist/miragem-privacy.zip 1.0.2 publicado permanece imutavel (release/tag
  // v1.0.2); o privacy.sh da raiz e' um hotfix pos-release para 15.3.4 que
  // exige nova release para ser embutido em data/privacy.sh no app.
  assert.equal(info.script_md5, '7cf98ea412d4b3f693e72112ffaa0ccf', 'data/privacy.sh no zip deve ser o agente da release 1.0.2');
});

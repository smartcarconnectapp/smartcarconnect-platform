const fs = require('node:fs');
const child = require('node:child_process');
const path = require('node:path');
const assert = require('node:assert/strict');
const { TextDecoder } = require('node:util');

const dir = path.join(__dirname, 'android');
const names = ['ProtectedTrackingService.java', 'ProtectedTrackingActivity.java', 'ProtectedControlPresentation.java'];
const strict = new TextDecoder('utf-8', { fatal: true });
const source = names.map((file) => strict.decode(fs.readFileSync(path.join(dir, file)))).join('\n');
assert.doesNotMatch(source, /\uFFFD|\?{3}/, 'corrupted Thai UI source');
const buildDir = path.dirname(process.argv[2]);
const dex = fs.readFileSync(path.join(buildDir, 'dex', 'classes.dex'));
const labels = [
  'SmartCarConnect: GPS เวลางาน', 'หยุดงาน', 'ตำแหน่งเฉพาะเวลางาน',
  'ข้ามรอบนี้: เชื่อมต่อไม่ได้ จึงไม่ได้เก็บตำแหน่ง', 'รอบนี้ยังไม่ได้รับการยืนยันจากเซิร์ฟเวอร์',
  'หยุดเก็บตำแหน่งบนเครื่องแล้ว รอเซิร์ฟเวอร์ยืนยันการหยุดงาน',
  'หยุดงานแล้ว เซิร์ฟเวอร์ยืนยันแล้ว',
  'ยังไม่ได้รับการยืนยันการถอนความยินยอมจากเซิร์ฟเวอร์',
  'เซิร์ฟเวอร์ยืนยันการถอนความยินยอมแล้ว หากต้องการเริ่มใหม่ให้ลงทะเบียนและยืนยันอีกครั้ง',
];
for (const label of labels) {
  assert.ok(source.includes(label), 'Thai label missing in source');
  assert.ok(dex.includes(Buffer.from(label + '\0', 'utf8')), 'Thai label missing in DEX');
}
const javaHome = process.env.JAVA_HOME;
assert.ok(javaHome, 'JAVA_HOME missing');
const jar = path.join(javaHome, 'bin', process.platform === 'win32' ? 'jar.exe' : 'jar');
assert.match(child.execFileSync(jar, ['--list', '--file', process.argv[2]], { encoding: 'utf8' }), /^classes\.dex\r?$/m);
console.log('PASS strict UTF-8 Thai source, 9 exact Thai labels in built DEX, and classes.dex present in APK');

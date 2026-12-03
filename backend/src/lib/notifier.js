// E-MAIL AOS CLIENTES - SMTP (nodemailer).
//
// Com SMTP_USER e SMTP_PASS definidos, o e-mail sai de verdade pelo servidor SMTP (padrão: Gmail, com "senha de app").
// Sem eles, cai na caixa de saída local: cada e-mail vira um arquivo .txt em DATA_DIR/outbox/ (no Compose, o volume
// "appdata", compartilhado pela API e pelo worker). Assim o projeto sobe e os testes rodam sem credenciais.
//
// Variáveis (todas opcionais, exceto SMTP_USER e SMTP_PASS para enviar de verdade):
//   SMTP_HOST   servidor SMTP                         (padrão: smtp.gmail.com)
//   SMTP_PORT   porta                                 (padrão: 465)
//   SMTP_SECURE "true" = TLS direto (465); "false" = STARTTLS (587). Padrão: true se a porta for 465
//   SMTP_USER   usuário (no Gmail, o próprio endereço)
//   SMTP_PASS   senha (no Gmail, a "senha de app" de 16 letras; espaços são ignorados)
//   SMTP_FROM   remetente exibido                     (padrão: "Arena Castelão <SMTP_USER>")
const fs = require('node:fs');
const path = require('node:path');
const nodemailer = require('nodemailer');
const { DATA_DIR } = require('../config');

const OUTBOX = () => path.join(DATA_DIR, 'outbox');

const smtpUser = () => (process.env.SMTP_USER || '').trim();
// A senha de app do Google é exibida em 4 blocos separados por espaço; o servidor espera sem eles
const smtpPass = () => (process.env.SMTP_PASS || '').replace(/\s+/g, '');

const isEnabled = () => !!(smtpUser() && smtpPass());

let transporter = null;
function getTransporter() {
  if (transporter) return transporter;
  const port = Number(process.env.SMTP_PORT) || 465;
  const secure = process.env.SMTP_SECURE ? process.env.SMTP_SECURE === 'true' : port === 465;
  transporter = nodemailer.createTransport({
    host: process.env.SMTP_HOST || 'smtp.gmail.com',
    port,
    secure,
    auth: { user: smtpUser(), pass: smtpPass() },
    connectionTimeout: 10000,
    greetingTimeout: 10000,
    socketTimeout: 20000
  });
  return transporter;
}

const fromAddress = () => process.env.SMTP_FROM || `Arena Castelão <${smtpUser()}>`;

// Sem confirmação de assinatura: o cliente recebe os e-mails da própria conta.
// "confirmed" = e-mails reais ativos; "local" = só a caixa de saída (a tela explica isso ao cliente).
async function subscribe() {
  return { status: isEnabled() ? 'confirmed' : 'local' };
}

async function subscriptionStatus() {
  return isEnabled() ? 'confirmed' : 'local';
}

function writeToOutbox({ to, subject, text }) {
  fs.mkdirSync(OUTBOX(), { recursive: true });
  const file = path.join(OUTBOX(), `${Date.now()}-${to.replace(/[^a-z0-9@._-]/gi, '_')}.txt`);
  fs.writeFileSync(file, `Para: ${to}\nAssunto: ${subject}\n\n${text}\n`, 'utf8');
  return { provider: 'local-outbox', file };
}

// Lança erro se o SMTP recusar: o worker tenta de novo (até 3 vezes) e registra EMAIL_FAILED.
async function sendEmail({ to, subject, text }) {
  if (!isEnabled()) return writeToOutbox({ to, subject, text });
  const info = await getTransporter().sendMail({ from: fromAddress(), to, subject, text });
  return { provider: 'smtp', messageId: info.messageId };
}

// Confere host, porta e credenciais sem enviar nada (usado por scripts/testar-smtp.js)
async function verify() {
  if (!isEnabled()) throw new Error('SMTP_USER e SMTP_PASS não estão definidos.');
  await getTransporter().verify();
}

module.exports = { isEnabled, subscribe, subscriptionStatus, sendEmail, verify };

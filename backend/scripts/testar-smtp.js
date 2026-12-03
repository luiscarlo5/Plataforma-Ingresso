// Testa a configuração de e-mail sem subir a stack.
//   node --env-file=../.env scripts/testar-smtp.js [destinatario]     (a partir de backend/)
// Sem destinatário, só confere conexão e login. Com destinatário, envia um e-mail de teste.
const notifier = require('../src/lib/notifier');

(async () => {
  if (!notifier.isEnabled()) {
    console.error('SMTP não configurado: defina SMTP_USER e SMTP_PASS no .env.');
    process.exit(1);
  }
  await notifier.verify();
  console.log(`Conexão e login SMTP ok (${process.env.SMTP_HOST || 'smtp.gmail.com'}).`);
  const to = process.argv[2];
  if (to) {
    const r = await notifier.sendEmail({ to, subject: 'Teste de e-mail - Arena Castelão', text: 'Se você recebeu isto, o SMTP está funcionando.' });
    console.log(`E-mail de teste enviado para ${to} (${r.messageId}).`);
  }
})().catch((e) => { console.error('Falha no SMTP:', e.message); process.exit(1); });

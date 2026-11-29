// Jogos iniciais: semeados no PostgreSQL quando a tabela está vazia.
// As datas são relativas ao dia da instalação (daqui a 7, 14 e 21 dias): com datas fixas, um banco
// novo criado depois delas ficaria com a vitrine vazia, porque a loja só mostra jogos futuros.
// Horário de Fortaleza (UTC-3).
function daysFromNow(days, hour, minute = 0) {
  const d = new Date();
  d.setUTCDate(d.getUTCDate() + days);
  d.setUTCHours(hour + 3, minute, 0, 0);
  return d.toISOString();
}

function seedEvents() {
  return [
    {
      id: 'match-1',
      teamHome: 'Fortaleza',
      teamAway: 'Ceará',
      stadium: 'Arena Castelão',
      date: daysFromNow(7, 16),
      price: 80.00,
      available: 320,
      category: 'Arquibancada',
      description: 'Clássico-Rei pelo Campeonato Brasileiro',
      bannerUrl: null,
      thumbnailUrl: null,
      processingStatus: 'completed'
    },
    {
      id: 'match-2',
      teamHome: 'Ceará',
      teamAway: 'Sport',
      stadium: 'Arena Castelão',
      date: daysFromNow(14, 18, 30),
      price: 60.00,
      available: 210,
      category: 'Cadeiras laterais',
      description: 'Rodada do Campeonato Brasileiro no Castelão',
      bannerUrl: null,
      thumbnailUrl: null,
      processingStatus: 'completed'
    },
    {
      id: 'match-3',
      teamHome: 'Ferroviário',
      teamAway: 'Fortaleza',
      stadium: 'Estádio Presidente Vargas',
      date: daysFromNow(21, 19),
      price: 40.00,
      available: 260,
      category: 'Arquibancada',
      description: 'Jogo no tradicional Presidente Vargas',
      bannerUrl: null,
      thumbnailUrl: null,
      processingStatus: 'completed'
    }
  ];
}

module.exports = { seedEvents };

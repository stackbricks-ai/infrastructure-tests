#!/usr/bin/env node
// Turns generated orders into CSV. Demonstration only.
const args = require('minimist')(process.argv.slice(2));
const _ = require('lodash');
const rows = _.times(Number(args.rows || 3), n => ({ order: 1000 + n, total: (n + 1) * 25 }));
console.log(['order,total', ...rows.map(r => `${r.order},${r.total}`)].join('\n'));

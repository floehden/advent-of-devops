import http from 'node:http';
import { message } from './message.js';

http.createServer((req, res) => res.end(`${message}\n`)).listen(3000);

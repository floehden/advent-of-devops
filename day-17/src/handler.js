'use strict';
// Lambda entry points: handler.hello, handler.createUser, handler.getUser, handler.listUsers.
// The AWS SDK v3 comes with the nodejs24.x runtime, so the zip contains only these two files.
const { DynamoDBClient } = require('@aws-sdk/client-dynamodb');
const { DynamoDBDocumentClient, GetCommand, PutCommand, ScanCommand } = require('@aws-sdk/lib-dynamodb');
const { createHandlers } = require('./app');

const table = process.env.TABLE_NAME;
// Created once per execution environment, outside the handlers: warm invocations reuse the client
// and its connections.
const client = DynamoDBDocumentClient.from(new DynamoDBClient({}));

const db = {
  async get(id) {
    const { Item } = await client.send(new GetCommand({ TableName: table, Key: { id } }));
    return Item ?? null;
  },
  // Never overwrite: an id that already exists is an error, not an update.
  async put(item) {
    await client.send(new PutCommand({ TableName: table, Item: item, ConditionExpression: 'attribute_not_exists(id)' }));
  },
  async list(limit, startKey) {
    const r = await client.send(new ScanCommand({ TableName: table, Limit: limit, ExclusiveStartKey: startKey }));
    return { items: r.Items ?? [], lastKey: r.LastEvaluatedKey };
  },
};

module.exports = createHandlers({ db, stage: process.env.STAGE, allowedOrigin: process.env.ALLOWED_ORIGIN });

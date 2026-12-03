import express from "express";

export function add(a: number, b: number): number {
  return a + b;
}

export function multiply(a: number, b: number): number {
  return a * b;
}

export const app = express();

app.get("/", (_req, res) => {
  res.type("text/plain").send("Hello from Advent of DevOps Day 4!");
});

app.get("/add/:a/:b", (req, res) => {
  const a = Number(req.params.a);
  const b = Number(req.params.b);
  if (Number.isNaN(a) || Number.isNaN(b)) {
    res.status(400).json({ error: "a and b must be numbers" });
    return;
  }
  res.json({ result: add(a, b) });
});

app.get("/health", (_req, res) => {
  res.json({ status: "ok" });
});

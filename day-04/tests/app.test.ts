import request from "supertest";
import { add, app, multiply } from "../src/app";

describe("math", () => {
  test("adds 1 + 2 to equal 3", () => {
    expect(add(1, 2)).toBe(3);
  });

  test("multiplies 2 * 3 to equal 6", () => {
    expect(multiply(2, 3)).toBe(6);
  });
});

describe("HTTP API", () => {
  test("GET / greets", async () => {
    const res = await request(app).get("/");
    expect(res.status).toBe(200);
    expect(res.text).toBe("Hello from Advent of DevOps Day 4!");
  });

  test("GET /add/2/3 returns 5", async () => {
    const res = await request(app).get("/add/2/3");
    expect(res.body).toEqual({ result: 5 });
  });

  test("GET /add/x/3 is a bad request", async () => {
    const res = await request(app).get("/add/x/3");
    expect(res.status).toBe(400);
  });

  test("GET /health is ok", async () => {
    const res = await request(app).get("/health");
    expect(res.body).toEqual({ status: "ok" });
  });
});

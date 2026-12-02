const { add, multiply } = require('./app');

test('adds 1 + 2 to equal 3', () => {
  expect(add(1, 2)).toBe(3);
});

test('multiplies 2 * 3 to equal 6', () => {
  expect(multiply(2, 3)).toBe(6);
});

test('deliberately failing: 2 + 2 is not 5', () => {
  expect(add(2, 2)).toBe(5);
});

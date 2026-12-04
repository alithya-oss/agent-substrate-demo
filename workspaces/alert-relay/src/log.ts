// One line per event on stdout, with a timestamp and a component name.
export const log = (level: "info" | "warn" | "error", msg: string): void => {
  const line = `${new Date().toISOString()} relay ${msg}`;
  if (level === "info") console.log(line);
  else console.error(line);
};

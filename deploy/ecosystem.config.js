// PM2 process definition for the API. `cluster` with 2 instances gives us a
// second worker to absorb a crash and lets reloads be zero-downtime; a t3.small
// has 2 vCPUs, so more would just add memory pressure.
module.exports = {
  apps: [
    {
      name: "mjk-api",
      cwd: "/srv/mjk/api",
      script: "dist/src/main.js",
      instances: 2,
      exec_mode: "cluster",
      max_memory_restart: "400M",
      env_file: "/srv/mjk/api/.env",
      error_file: "/srv/mjk/logs/api-error.log",
      out_file: "/srv/mjk/logs/api-out.log",
      time: true,
    },
  ],
};

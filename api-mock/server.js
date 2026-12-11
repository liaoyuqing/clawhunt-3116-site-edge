const http = require("http");

const PORT = Number(process.env.PORT || 8000);

const sitePayload = {
  site: {
    name: "会员空间平台",
    tagline: "产业资源连接 · 会员服务与空间运营",
    sections: ["入驻申请", "资源对接", "活动与内容"],
    contact: { email: "hello@example.test", phone: "000-0000-0000" }
  }
};

const server = http.createServer((req, res) => {
  const url = new URL(req.url, "http://upstream");

  if (url.pathname === "/healthz" && (req.method === "GET" || req.method === "HEAD")) {
    res.writeHead(200, { "content-type": "application/json" });
    res.end(JSON.stringify({ status: "ok", service: "content-api" }));
    return;
  }

  if (url.pathname === "/api/site" && (req.method === "GET" || req.method === "HEAD")) {
    res.writeHead(200, {
      "content-type": "application/json; charset=utf-8",
      "cache-control": "no-store",
      "x-upstream": "content-api"
    });
    res.end(JSON.stringify(sitePayload));
    return;
  }

  res.writeHead(404, { "content-type": "application/json" });
  res.end(JSON.stringify({ error: "not_found" }));
});

server.listen(PORT, "0.0.0.0", () => {
  console.log(`content-api mock listening on ${PORT}`);
});

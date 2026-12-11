import Head from "next/head";

export default function Home({ siteName, icpLicense, year }) {
  return (
    <>
      <Head>
        <title>{siteName}</title>
        <meta name="description" content="会员空间平台官网首页" />
        <meta name="viewport" content="width=device-width, initial-scale=1" />
      </Head>
      <main>
        <h1>{siteName}</h1>
        <p className="tagline">产业资源连接 · 会员服务与空间运营</p>
        <section className="card">
          <h2>把空间、资源与人连接起来</h2>
          <p>
            平台面向会员企业与招商团队，提供入驻申请、资源对接、活动与内容服务。
            本页为生产部署演示页，静态资源由边缘节点直出，接口由内容服务提供。
          </p>
        </section>
        <footer>
          <p>© {year} {siteName}</p>
          <p data-testid="icp">{icpLicense}</p>
        </footer>
      </main>
    </>
  );
}

// 备案号在运行时从环境变量注入，构建产物中不含真实号码。
export async function getServerSideProps() {
  return {
    props: {
      siteName: process.env.SITE_NAME || "会员空间平台",
      icpLicense: process.env.ICP_LICENSE || "备案号未配置",
      year: new Date().getFullYear()
    }
  };
}

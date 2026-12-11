# EREST server (apna chhota server)

App ka **EREST** page is server se baat karta hai: link se video download (yt-dlp) aur
apni video par awaaz + effects (ffmpeg).

## Render par free deploy
1. Ye branch `main` me merge hone ke baad https://render.com par GitHub se login karo.
2. **New → Blueprint** → apni repo chuno. `render.yaml` apne aap server bana dega.
3. Service ke **Environment** me `EREST_API_KEY` ki value dekho (Render ne khud banayi hai). Copy karo.
4. App me: hamburger menu → EREST → ⚙ settings → Server URL (`xyz.onrender.com`) + API key → **Test** → Save.

API key kabhi repo ya app ke code me mat daalo (repo public hai).

## Zaroori baatein
- Free Render server 15 min khali rehne par so jata hai; pehli request ~1 min leti hai.
- Free CPU dheema hai: lambi video remix me kai minute lag sakte hain.
- YouTube/Instagram kabhi data-center IP block karte hain ("login chahiye"). Tab `EREST_COOKIES`
  env me browser cookies (Netscape format) daalo, ya server kisi aur jagah chalao.
- yt-dlp purana hone par chalna band ho jata hai: server redeploy karo (naya version aa jata hai).
- Files server par sirf 30 min rehti hain.

## Limits (env se badlo)
`EREST_MAX_UPLOAD_MB=200`, `EREST_MAX_DOWNLOAD_MB=300`, `EREST_MAX_DURATION_S=900`, `EREST_JOB_TTL_S=1800`, `EREST_WORKERS=2`.

## Kanooni
Sirf apni ya jiski ijazat ho wahi video download karo. Doosron ki video/music ka
istemal platform ke rules aur copyright ke khilaf ho sakta hai.

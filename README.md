# joobs — plt_departments

سورس ریسورس FiveM به نام **plt_departments** (Department Creator by Pluto Dev) که از آرشیو `plt_departments.rar` استخراج شده و داخل این ریپو نگهداری می‌شود تا هر تغییری روی همین سورس اعمال شود.

## ساختار

```
plt_departments/
├── fxmanifest.lua          # مانیفست ریسورس
├── plt_departments.sql     # دیتابیس
├── client/                 # اسکریپت‌های کلاینت (main, officer_menu, dispatch, k9, radar, alpr, ...)
├── server/                 # اسکریپت‌های سرور
├── shared/                 # config.lua ، framework.lua ، inventory.lua
├── lib/                    # lib کلاینت و سرور
├── data/                   # bolos.json
├── stream/                 # فایل‌های استریم (انیمیشن‌ها و ...)
└── web/                    # رابط کاربری (NUI)
```

## دانلود زیپ

از صفحه ریپو روی GitHub:

- **Code → Download ZIP** (برای همین برنچ)
- یا لینک مستقیم: `https://github.com/callamir56/joobs/archive/refs/heads/arena/af5609a7-joobs.zip`

بعد از دانلود، پوشه `plt_departments` داخل زیپ قرار دارد؛ همان را در پوشه `resources` سرور خودتان بگذارید.

## نصب سریع

1. پوشه `plt_departments` را در `resources` قرار دهید.
2. فایل `plt_departments.sql` را در دیتابیس ایمپورت کنید.
3. در `server.cfg` اضافه کنید:

```
ensure plt_departments
```

4. تنظیمات را در `plt_departments/shared/config.lua` انجام دهید.

## دانلود سورس

نسخه فشرده اصلی (`plt_departments.rar`) در کامیت قبلی این ریپو (`Add files via upload`) موجود است؛ در این برنچ سورس به‌صورت باز و قابل ویرایش قرار گرفته است.

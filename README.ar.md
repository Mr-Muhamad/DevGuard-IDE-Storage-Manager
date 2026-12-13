# DevGuard — مدير مساحة الـ IDEs ووكلاء الذكاء الاصطناعي

[English Documentation (README)](README.md)

أداة **Portable** خفيفة جداً (أقل من **1 MB**) لنظام **Windows 10/11** مبنية بـ PowerShell + WPF المدمجين في ويندوز بدون أي متطلبات خارجية. صُممت لحل مشكلة امتلاء بارتيشن `C:` بسرعة بسبب مخلفات وكلاء البرمجة (`ZCode`, `Codex`, `Antigravity/Gemini`, `DeepAI Code`, `Cursor`)، وبيئات التطوير (`VS Code`, `Android SDK`, `Flutter`, `Gradle`)، ومديري الحزم (`npm`, `uv`, `pip`, `Pub`, `Playwright`).

---

## المميزات الرئيسية

- **صفر متطلبات (0 MB Dependencies):** يشتغل مباشرة على أي ويندوز خام بدون تثبيت Python أو Node أو .NET أو Rust.
- **ذكي وآمن:** يتخطى الملفات المفتوحة أثناء تنظيف `Temp`، ويتأكد إن برامج مثل `VS Code` أو `ZCode` مقفولة قبل نقل مجلداتها، وينفذ النسخ والتحقق قبل إنشاء الـ Junction.
- **يكتشف البارتيشنات تلقائياً:** يبحث عن البارتيشنات الثانوية (`D:`, `E:`, `F:`...) ويختار أكبرها مساحة تلقائياً، مع إمكانية اختيار أي مسار مخصص عبر `Browse...`.
- **جاهز لتغيير الويندوز:** يحفظ كل روابط الـ Junctions ومتغيرات البيئة وقائمة برامجك (`winget`) على البارتيشن الثانوي، لتستعيد كل شيء بضغطة واحدة بعد الفورمات.

---

## شرح الشاشات بالصور

### 1. شاشة المراقبة (`Monitor`)
![Monitor Arabic](docs/screenshots/01-monitor-ar.png)

### 2. شاشة التنظيف الذكي (`Smart Clean`)
![Smart Clean Arabic](docs/screenshots/02-smart-clean-ar.png)

### 3. شاشة النقل وتوجيه الكاشات (`Move & Env`)
![Move and Env Arabic](docs/screenshots/03-move-and-env-ar.png)

### 4. شاشة الاستعادة بعد تغيير الويندوز والصيانة التلقائية
![Backup and Restore Arabic](docs/screenshots/04-backup-restore-ar.png)

---

## التشغيل السريع

1. ضع مجلد `DevGuard` على بارتيشن ثانوي (مثل `D:\DevHub\DevGuard` أو `E:\DevHub\DevGuard`) حتى لا يتأثر عند فورمات `C:`.
2. اضغط دبل كليك على **`Launch-DevGuard.vbs`** (أو `Launch-DevGuard.bat`).
3. اتبع الشرح المرقم على الصور أعلاه بالترتيب: تنظيف آمن -> توجيه متغيرات البيئة ونقل المجلدات الكبيرة -> حفظ البروفايل قبل أي تغيير للويندوز.

## الترخيص

[MIT License](LICENSE)

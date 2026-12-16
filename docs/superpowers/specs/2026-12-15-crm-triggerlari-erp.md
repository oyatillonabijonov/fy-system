# FY-System ERP: CRM triggerlari

Claude Code uchun topshiriq. Sana: 2026-12-15, 2-nashr (tadbir suratlari SMS'i qo'shildi). Buyurtmachi: Nuriddin. Dasturchi: Oyatillo.

Bu yagona va yakuniy matn. Oldin yuborilgan promptlar (1–6-versiyalar) va shu faylning 1-nashri bo'lsa, ular bekor.
Faqat FY-System ERP loyihasiga tegishli, sayt kodi o'zgarmaydi.

**Oyatillo uchun:** faylni loyiha ildiziga qo'ying va Claude Code'ga shunday yozing:

> 2026-12-15-crm-triggerlari-erp.md faylini to'liq o'qi va 0-bosqichdan boshla. Rejani ko'rsat, men tasdiqlamaguncha kod yozma.

---

## 1. Maqsad

CRM voronkasining istalgan bosqichiga avtomatik trigger qo'shish, yoqish va o'chirish mumkin bo'lsin. Bitim bosqichga o'tganda yoki bosqichda ma'lum vaqt tursa, ERP o'zi SMS yuboradi, vazifa ochadi yoki boshqa amalni bajaradi.

Namuna: amoCRM'dagi avtomatik voronka, ya'ni bosqich ustunlari ichida trigger kartalari.

Nega kerak (ERP, 15-noyabr – 15-dekabr 2026):

- 295 ta yutqazilgan bitimdan 96 tasining sababi "Javob bermadi".
- 150 ta ochiq bitimda birorta ham vazifa yo'q.

## 2. Buzilmaydigan qoidalar

1. **Mavjud voronkalarga tegma.** Triggerlar faqat shu modul chiqqandan keyin yaratilgan voronkalarda ishlaydi. Hozirgi voronkalarda umumiy tugma o'chiq turadi: "Umumiy", "Asosiy voronka", "Kaizen - Intensive", "Biznes nonushta 11", "Kaizen + Metrikalar CRM", "Biznes nonushta 12". Ularni keyinroq faqat admin yoqa oladi.
2. **"Biznes nonushta 12" hozir sotuvda (tadbir 24-dekabr).** Uning bitimlari, vazifalari va sozlamalari o'zgarmasin.
3. **Migratsiya hech narsani ishga tushirmasin.** Bazani yangilash paytida SMS ketmaydi, vazifa ochilmaydi.
4. **Ishlab chiqishda haqiqiy SMS ketmasin.** `SMS_DRY_RUN` kabi sozlama qo'sh, standart yoqilgan. U yoqilganda SMS faqat tarixga yoziladi. Haqiqiy sinov faqat Oyatillo ruxsat bergan jamoa raqamlariga.
5. Mavjud voronka, bosqich, bitim va vazifalarni o'chirma, nomini o'zgartirma.
6. Eskiz login va paroli faqat server sozlamalarida turadi. Kodga, brauzerga va git'ga tushmasin.

## 3. 0-bosqich: avval o'rgan, keyin yoz

Kodni ko'rib chiq va quyidagilarga javob bilan qisqa reja yoz. **Reja tasdiqlanmaguncha kod yozma.**

- Bitim bosqichi qanday yo'llar bilan o'zgaradi: sudrab o'tkazish, karta, ommaviy ko'chirish, `copy_leads`, sayt formasi, API, to'lov kiritilganda.
- Voronka tadbirga qanday bog'langan. Tadbirning tugash sanasi va ishtirokchilar ro'yxati (telefon, to'lov holati) qayerda saqlanadi.
- To'lovlar qayerda saqlanadi, qisman va to'liq to'lov qanday ajratiladi.
- Mavjud "Javobsiz qo'ng'iroq — qayta qo'ng'iroq qiling" vazifasi qanday ochiladi.
- Yutqazish sababi oynasi qanday ishlaydi ("Qayta aloqa" oynasiga namuna bo'lishi mumkin).
- Eskiz ulanishi bormi. Eskiz kabinetida matnlarning ko'pi "Sms shlyuz orqali qo'shilgan" deb turibdi, demak API'ga ulangan tizim bor. ERP'da SMS yuborish kodi bo'lsa, yangisini yozma, o'shani ishlat.
- Rejalashtirilgan ishlar (cron yoki navbat) va xodimlarga bildirishnoma mexanizmi bormi.
- Rollar va huquqlar qanday tekshiriladi.

Rejada ko'rsat: qaysi fayllar o'zgaradi, baza o'zgarishlari, xavflar, bosqichlar. Bu hujjat mavjud kodga zid kelgan joyni alohida ayt.

## 4. Atamalar

| Atama | Ma'nosi |
|---|---|
| Bitim | Sotuv bitimi (lead / deal) |
| Voronka | Pipeline |
| Bosqich | Stage |
| Trigger | Voqea + vaqt + amal |
| Navbat | Vaqti kelishini kutayotgan amallar |

Odatdagi voronka: Yangi lid → Qayta aloqa → Ma'lumot berildi → To'lov (yutilgan) / Muvaffaqiyatsiz (yutqazilgan).

## 5. Trigger tuzilishi

**Trigger = voqea + qachon bajarilsin + amal.**

Foydalanuvchi istalgan voqeani istalgan amal bilan birlashtiradi. Bitta bosqichda istalgancha trigger turadi, ular bir-biridan mustaqil ishlaydi.

### 5.1. Voqea

Standart tanlov: bitim bosqichga o'tganda.

| Guruh | Voqealar |
|---|---|
| Bosqich | Bosqichga o'tganda; bosqichda yaratilganda; o'tganda yoki yaratilganda |
| To'lov | Qisman to'lov kiritilganda; to'liq to'langanda |
| Vazifa | Vazifa muddati o'tganda; bitimda ochiq vazifa qolmaganda |
| Bitim | Mas'ul o'zgarganda; mijoz saytdan qayta ariza qoldirganda |
| Vaqt | Tadbirdan N kun oldin yoki keyin, soat HH:MM da; aniq sana va soatda |

- Trigger qaysi bosqich ustunida tursa, faqat o'sha bosqichdagi bitimlarga ishlaydi.
- To'lov, vazifa va vaqt voqealari uchun "Hamma ochiq bosqichlar" ustuni ham bo'ladi. Masalan, mijoz to'liq to'lasa, qaysi bosqichda turganidan qat'i nazar "To'lov"ga o'tadi. Bu ustunda bosqich qayta tekshirilmaydi, faqat bitim ochiqligi tekshiriladi.
- Sayt formasidan tushgan yangi bitimda "yaratilganda" triggeri ishlaydi.
- "Tadbirdan N kun oldin" boshlanish sanasidan, "tadbirdan N kun keyin" **tugash sanasidan** hisoblanadi (Tog' Safari 3 kun davom etadi).
- Tadbir voqealarida "Kimga" tanlovi bor: shu bosqichdagi bitimlar (standart) yoki tadbirning to'lov qilgan ishtirokchilari.

### 5.2. Qachon bajarilsin

Majburiy maydon, formada uchta tugma:

1. **Darhol**
2. **5 daqiqadan keyin**
3. **Boshqa vaqt:** son kiritiladi va birlik tanlanadi (daqiqa, soat, kun). Masalan, 20 soat yoki 2 kun.

Qoidalar:

- Vaqt lid shu bosqichga tushgan (yoki tanlangan voqea bo'lgan) aniq soatdan hisoblanadi.
- "Vaqt" guruhidagi voqealarda bu maydon ko'rinmaydi.
- Vaqti kelganda bitim hali shu bosqichda bo'lsagina amal bajariladi.
- Bitim chiqib ketib, qaytib kelsa, vaqt qaytadan hisoblanadi.
- "Muvaffaqiyatsiz" bosqichida ham xuddi shunday ishlaydi.
- Bir nechta eslatma kerak bo'lsa, bosqichga alohida triggerlar qo'yiladi: biri 20 soatdan, ikkinchisi 3 kundan keyin.
- Kartada vaqt ochiq yoziladi: "darhol", "2 kundan keyin".

### 5.3. Amal

**1-bosqichda:**

| Amal | Sozlamasi |
|---|---|
| SMS yuborish | Eskiz matni, "Muhim SMS" belgisi |
| Vazifa ochish | Matn, muddat, mas'ul (standart: bitim mas'uli) |
| Vazifalarni yopish | Hammasi yoki faqat trigger ochganlari |
| Bosqichni o'zgartirish | Bosqich. Yutqazilgan bosqich tanlansa, sabab majburiy |
| Mas'ulni o'zgartirish | Aniq xodim yoki tanlangan xodimlar o'rtasida navbat bilan |
| Xodimga xabar | Mavjud bildirishnoma orqali: kimga, matn |

**2-bosqichda:** boshqa voronkada bitim ochish (asl bitim o'zgarmaydi, takror ochilmaydi), tadbir ishtirokchisiga qo'shish (to'lovda o'zi qo'shilmayotgan bo'lsa), teg qo'shish yoki olib tashlash, bitim maydonini to'ldirish yoki izoh yozish, Telegram bot xabari, webhook.

Yangi voqea yoki amal qo'shish oson bo'ladigan qilib yoz. Tayyor bo'lmagan amal ekranda ko'rinmasin.

## 6. Ekranlar

### 6.1. Triggerlar ekrani

Voronka sozlamalarida "Triggerlar" bo'limi.

```
[x] Voronkadagi hamma triggerlar yoqilgan        [Nusxalash] [Shablonlar]

 Yangi lid        | Qayta aloqa      | Ma'lumot berildi | To'lov           | Muvaffaqiyatsiz
------------------+------------------+------------------+------------------+-----------------
 Mas'ul       [x] | SMS          [x] | SMS          [x] | SMS          [x] | Vazifa       [x]
 Navbat bilan     | Bog'lana olmadik | Eslatma          | Joyingiz band    | Eskilarini yopish
 darhol           | 5 daqiqadan keyin| 20 soatdan keyin | 5 daqiqadan keyin| darhol
                  |                  |                  |                  |
 Vazifa       [x] | Vazifa       [x] | Xodimga xabar[x] | SMS          [x] | [+ Trigger]
 Qo'ng'iroq qilish| Qayta qo'ng'iroq | Bitim qotib qoldi| Tadbir eslatmasi |
 darhol           | darhol           | 4 kundan keyin   | 1 kun oldin,11:00|
                  |                  |                  |                  |
 [+ Trigger]      | [+ Trigger]      | [+ Trigger]      | [+ Trigger]      |
```

- Har kartada: turi, nomi, vaqti, yoqish-o'chirish tugmasi.
- "+ Trigger": noldan yig'ish yoki shablondan boshlash. Shablon faqat formani to'ldiradi, hamma maydoni o'zgaradi.
- Triggerni tahrirlash, nusxalash, boshqa bosqichga sudrab o'tkazish, o'chirib tashlash mumkin.
- Yangi trigger o'chiq holda saqlanadi, foydalanuvchi o'zi yoqadi.
- "Hozirgi bitimlarga ham qo'llash" belgisi standart o'chiq. Yoqilsa, nechta bitim va nechta SMS ekani ko'rsatiladi va tasdiq so'raladi.
- "Shablon qilib saqlash" (2-bosqich).
- "Nusxalash" (2-bosqich): hamma triggerni boshqa voronkaga ko'chiradi. Bosqichlar nomi bo'yicha moslanadi, mos kelmaganini foydalanuvchi tanlaydi. Nusxalar o'chiq keladi, SMS matni qayta tanlanmaguncha SMS triggeri yoqilmaydi.

### 6.2. SMS triggerini qo'shish oynasi

```
 Bosqich                          SMS matni (Eskiz'da tasdiqlangan)
 [ Qayta aloqa               ]    [Shu tadbir] [Umumiy] [Hammasi]   [Yangilash]
                                  [ Qidirish...                                ]
 Voqea
 [ Bosqichga o'tganda        ]    ( ) Biznes nonushta · Servis · 170 so'mgacha
                                      Afsus, sizga bog'lana olmadik :( ...
 Qachon bajarilsin
 [Darhol] [5 daqiqa] [Boshqa]     (o) Biznes nonushta · Reklama · 370 so'mgacha
                                      Ikkinchi marta bog'lana olmadik :( ...
 Lid shu bosqichga tushgandan
 [ 2 ] [ kun v ]  keyin           ( ) Tog' Safari · boshqa tadbir
                                      Tanlansa, ogohlantirish chiqadi
 [ ] Muhim SMS
                                  [Sinov SMS]                        [Saqlash]
```

### 6.3. "Qayta aloqa" oynasi (majburiy javob)

Bitim "Qayta aloqa"ga sudrab yoki kartadan o'tkazilganda chiqadi.

```
 Mijoz bilan nima bo'ldi?                  Qachon qo'ng'iroq qilasiz?
 +------------------------------------+    [2 soatdan keyin] [Ertaga 11:00]
 | Telefonni ko'tarmadi               |    Yoki sana va soat
 +------------------------------------+    [ 18-dekabr, juma ] [ 15:30 ]
 +------------------------------------+    Izoh (ixtiyoriy)
 | Gaplashdim, keyinroq dedi          | -> [ Sherigi bilan gaplashib ko'radi ]
 +------------------------------------+
 Bekor qilish                              [Saqlash]  (vaqt tanlanmaguncha o'chiq)
```

| Javob | Bitim | SMS va bosqich triggerlari | Vazifa |
|---|---|---|---|
| Telefonni ko'tarmadi | Ko'chadi | Ishlaydi | Triggerda bo'lsa, trigger ochadi |
| Gaplashdim, keyinroq dedi | Ko'chadi | Ishlamaydi | Tanlangan vaqtga, mas'ulga ochiladi. Izoh bitimga yoziladi |
| Bekor qilish | Eski bosqichida qoladi | Ishlamaydi | Ochilmaydi |

Qoidalar:

- Bosqich sozlamasida "O'tkazganda qo'ng'iroq natijasi so'ralsin" belgisi bor. Yangi voronkada "Qayta aloqa" nomli bosqichda standart yoqilgan, boshqa bosqichlarda o'chiq. Mavjud voronkalarda hamma joyda o'chiq.
- Oyna tashqarisini bosish, Esc yoki orqaga tugmasi oynani yopmaydi. Chiqish yo'li faqat javob yoki "Bekor qilish".
- O'tib ketgan vaqtni tanlab bo'lmaydi.
- **Bitimning ko'chishi, javob va vazifa bitta tranzaksiyada saqlanadi.** Javob saqlanmaguncha bitim bazada ko'chmaydi. Sahifa yopilsa yoki internet uzilsa, bitim eski bosqichida qoladi.
- Shu bosqichda turgan bitim kartasida "Qo'ng'iroq natijasi" tugmasi bor, u shu oynani ochadi. Bu yerda "Bekor qilish" oynani yopadi va hech narsani o'zgartirmaydi.

Takroriy javoblar:

| Oldingi javob | Yangi javob | Natija |
|---|---|---|
| Ko'tarmadi | Keyinroq dedi | Navbatdagi SMS va trigger ochgan vazifa bekor bo'ladi, tanlangan vaqtga yangi vazifa ochiladi |
| Ko'tarmadi | Ko'tarmadi | Navbat o'z vaqtida davom etadi, vaqt qaytadan boshlanmaydi |
| Keyinroq dedi | Ko'tarmadi | Bosqich triggerlari shu paytdan boshlab ishlaydi |
| Keyinroq dedi | Keyinroq dedi | Oldingi ochiq qo'ng'iroq vazifasining vaqti yangilanadi, ikkinchisi ochilmaydi |

- Ommaviy ko'chirish, `copy_leads`, import, API yoki trigger orqali o'tganda oyna chiqmaydi. Javob bo'lmagani uchun bu bosqichning "bosqichga o'tganda" triggerlari ishlamaydi. Sotuvchi keyin kartadagi tugma orqali javob bersa, ishlaydi.
- Har javob tarixga yoziladi: kim, qachon, nima tanladi.
- Oyna telefon ekranida ham qulay bo'lsin.

## 7. SMS matnini tanlash

Bir vaqtda ikki va undan ko'p tadbir sotilishi mumkin. Har mijozga o'z tadbirining SMS'i borishi shart.

- Ro'yxat Eskiz'dan olinadi, faqat "Tasdiqlangan" matnlar. "Yangilash" tugmasi va kunlik avtomatik yangilash bor.
- Har matnda: to'liq matn, Eskiz ID, belgilar soni, Servis yoki Reklama turi, narxi.
- Bir xil matnlar Eskiz'da bir necha marta uchraydi (ba'zisi faqat qator belgisi bilan farq qiladi). Ro'yxatda bitta bo'lib chiqsin. Servis turi bo'lsa, o'sha tanlanadi.
- Har matnga ERP'da tadbir belgisi qo'yiladi: aniq tadbir yoki "Umumiy". Eskiz'dagi matn o'zgarmaydi.
- Filtrlar: "Shu tadbir" (voronka bog'langan tadbir, standart), "Umumiy", "Hammasi".
- Boshqa tadbirning yoki belgisi yo'q matn tanlansa, ogohlantirib, tasdiq so'ra.
- Voronka tadbirga bog'lanmagan bo'lsa, "Hammasi" ochiladi va tadbirga bog'lash taklif qilinadi.
- Tadbir sanasi o'tgach voronkaning SMS triggerlari o'zi to'xtaydi. Mustasno: "tadbirdan keyin" voqeasi, hamda "Muvaffaqiyatsiz" bosqichida "Umumiy" yoki hali o'tmagan tadbir belgisi bor matnlar.
- "Sinov SMS" matnni tanlangan xodim raqamiga yuboradi.
- Matn Eskiz'dagi asl nusxadan o'zgartirilmasdan, qator tashlashlari bilan yuboriladi. Ism yoki o'zgaruvchi qo'shilmaydi: matn moderatsiyadan o'tgan nusxa bilan bir xil bo'lishi kerak. (2026-12-16 dan: matnda {ism}, {tadbir}, {tadbir_sana}, {tolangan_summa}, {qoldiq_summa} bo'lishi mumkin. Eskiz ularni bo'sh joy (%w{1,10}) bilan tasdiqlaydi, trigger mijozning ma'lumotini qo'yadi; ma'lumot yetishmasa SMS ketmaydi.)

Eskiz API (amaldagi hujjatidan tekshirib ol): manzil `https://notify.eskiz.uz/api`, token `/auth/login`, yuborish `/message/sms/send`, yuboruvchi `4546`. Matnlar ro'yxatini olish yo'lini rasmiy hujjatdan top. Agar API tasdiqlangan matnlar ro'yxatini bermasa, to'xtab, shuni ayt.

### 7.1. Tadbir suratlari havolasi

Maqsad: tadbir tugagandan 4 kun keyin to'lov qilgan mijozlarga rasmlar havolasi SMS bilan avtomatik boradi. Rasmning o'zi emas, faqat havola.

**Muammo:** Eskiz matnni havolasi bilan birga oldindan tasdiqlaydi, rasmlar esa tadbirdan keyin tayyor bo'ladi. **Yechim:** har tadbirga oldindan ma'lum, o'zgarmas qisqa havola.

```
 Tadbir kartasi: Suratlar
 Qisqa havola (SMS'da turadi)     [ <domen>/r/bn13        ] [Nusxa olish]
 Rasmlar turgan joy               [ https://...           ] [Tekshirish] [Saqlash]
 Holat: rasmlar kutilmoqda · SMS: 4 kundan keyin, 11:00 · 46 kishiga
```

- Tadbir yaratilganda ERP qisqa havolani o'zi ochadi, masalan `/r/bn13`. Uni tahrirlash mumkin, SMS ketgandan keyin o'zgarmaydi. Domenni Oyatillo tanlaydi, qisqa va `fikryetakchilari.uz` ostida bo'lgani ma'qul.
- Qisqa havola "Rasmlar turgan joy"ga yo'naltiradi (Google Drive, Yandex Disk, Telegram va hokazo). U hali bo'sh bo'lsa, "Rasmlar tayyorlanmoqda" degan sodda sahifa ochiladi. Sahifa telefonda ochiladi va kirish (login) so'ramaydi.
- Shu tufayli SMS matni qisqa havola bilan tadbirdan oldin Eskiz moderatsiyasiga beriladi.
- "Tekshirish" havola begona odamga ochilishini tekshiradi. Login so'rasa yoki ochilmasa, ogohlantiradi.

**Kimga:** tadbirning to'lov qilgan ishtirokchilari (qisman yoki to'liq), faqat voronkadagi bitimlar emas. Voronkadan tashqari sotilganlar va bitta xaridor olgan bir nechta o'rin ham ishtirokchilar ro'yxatida turadi. Bitta raqamga shu tadbir bo'yicha bitta SMS.

**Havola tayyor bo'lmasa, SMS ketmaydi:**

| Payt | Nima bo'ladi |
|---|---|
| Tadbir tugagandan 2 kun keyin, joy bo'sh | Tadbir mas'uliga vazifa: "Rasmlar havolasini qo'ying" |
| 4-kun 11:00, joy to'ldirilgan | SMS ketadi |
| 4-kun 11:00, joy bo'sh | SMS to'xtab turadi, tadbir mas'uli va adminga xabar boradi |
| Havola keyinroq qo'yildi | SMS keyingi 11:00 da ketadi |
| 14 kun ichida qo'yilmadi | SMS bekor bo'ladi, sababi tarixga yoziladi |

- Kun soni (4) va soat (11:00) triggerda o'zgaradi.
- Trigger yoqilayotganda tanlangan SMS matnida shu tadbirning qisqa havolasi borligi tekshiriladi. Bo'lmasa, ogohlantirish chiqadi va trigger yoqilmaydi.
- Yuborilganlar tadbir kartasida ko'rinadi: nechta ketdi, nechta ketmadi va sababi, havola necha marta ochildi.

## 8. Bajarish tartibi

```
voqea -> trigger va umumiy tugma yoqilganmi? -> navbatga yoziladi (bajarilish vaqti bilan)
      -> vaqti keldi -> qayta tekshiruv -> amal -> bitim tarixi
                                 \-> mos kelmasa: bekor, sababi tarixga
```

Bajarishdan oldin qayta tekshiriladi:

1. Umumiy tugma va trigger hali yoqilganmi.
2. Bitim hali shu bosqichdami ("Hamma ochiq bosqichlar" uchun: bitim ochiqmi).
3. Oyna yoqilgan bosqichda oxirgi javob "Ko'tarmadi"mi.
4. SMS uchun: 9-bo'limdagi chegaralar.
5. Tadbir suratlari SMS'i uchun: "Rasmlar turgan joy" to'ldirilganmi (7.1).

Ishonchlilik:

- Bitta voqea bitta triggerni faqat bir marta ishga tushiradi. Server qayta ishga tushsa yoki ikkita ishchi parallel ishlasa ham SMS ikki marta ketmasin. Buni bazadagi yagona kalit (unique) bilan ta'minla.
- Tarmoq xatosida 3 martagacha qayta urinadi. Eskiz so'rovni qabul qilgani noma'lum bo'lsa, qayta yuborma, "tekshirish kerak" deb belgila.
- Bitta amaldagi xato boshqa triggerlarni to'xtatmasin.

### Yoqish va o'chirish

- Bitta trigger o'chirilsa, faqat uning navbatdagi amallari bekor bo'ladi.
- Umumiy tugma o'chirilsa, voronkadagi hamma navbat bekor bo'ladi. Har triggerning o'z holati saqlanib qoladi.
- Qayta yoqilganda faqat yangi voqealarga ishlaydi.

## 9. Himoya qoidalari

Hamma triggerga o'z-o'zidan amal qiladi.

| Qoida | Tafsiloti |
|---|---|
| Takror SMS yo'q | Bitta bitimda bitta matn faqat bir marta |
| Bitim bo'yicha chegara | Bitta bitimga jami ko'pi bilan **6 ta** SMS, sozlamada o'zgaradi |
| Kunlik chegara | Bitta raqamga kuniga ko'pi bilan 1 ta SMS, hamma voronka bo'yicha birga. Ortiqchasi ertasi kuni 09:00 ga suriladi va qayta tekshiriladi |
| "Muhim SMS" | Bitim va kunlik chegaraga kirmaydi (to'lov tasdig'i, tadbir eslatmasi, tadbir suratlari) |
| Raqam | `998` + 9 raqam. Noto'g'ri yoki chet el raqamiga yuborilmaydi, sababi yoziladi |
| Rad etish | Mijoz kartasida "SMS yuborilmasin" belgisi hamma SMS'ni to'xtatadi |
| Ommaviy amallar | Ommaviy ko'chirish, `copy_leads` va importda triggerlar ishlamaydi. 5-dekabrda bir kunda 134 ta bitim qo'shilgan |
| Aylanib qolish | Trigger ko'chirgan bitimda "Bosqichni o'zgartirish" triggeri qayta ishlamaydi. Yangi bosqichning boshqa triggerlari ishlaydi |
| Vazifalar | Bitim bosqichdan chiqsa, oldingi bosqichda trigger ochgan vazifa yopiladi, keyin yangisi ochiladi. Xodim qo'lda ochganiga tegilmaydi. Baribir ochiq qo'ng'iroq vazifasi qolsa, ikkinchisi ochilmaydi |
| Vaqt | Hamma vaqt Asia/Tashkent. Ish kunlari dushanba–shanba, 09:00–18:00 (vazifa muddatlari uchun), sozlamada o'zgaradi |

~~SMS yuborish soatiga cheklov yo'q: SMS trigger belgilagan vaqtda ketadi.~~ **Bekor qilindi (buyurtmachi, 2026-12-16), o'rniga (124-migratsiya):**

- Reklama SMS faqat 09:00–18:00 da ketadi, kechrog'i keyingi 09:00 ga suriladi. Trigger, SMS bo'limi, mijoz va bitim kartasi uchun bir xil; "Muhim SMS" chetlab o'tmaydi. Eslatma (to'lov tasdig'i, tasdiqlash kodi) istalgan soatda ketadi.
- Matn turini admin Shablonlar'da belgilaydi (Eskiz'ga qayta ketmaydi); yangi matn — Reklama.
- Kutgan trigger SMS ketishidan oldin bitim hali shu bosqichda ekani qayta tekshiriladi.
- Kunlik chegaraga tushgan SMS tashlanmaydi, keyingi bo'sh kunning 09:00 iga qo'yiladi.

## 10. Huquqlar

- Yangi voronkalarda trigger yaratish, o'zgartirish, yoqish, o'chirish: admin, loyiha menejerlari, sotuvchilar.
- Mavjud voronkalarda umumiy tugmani yoqish: faqat admin.
- Har o'zgarish yoziladi: kim, qachon, eski va yangi qiymat.
- O'chirib tashlangan trigger arxivda qoladi.

## 11. Tayyor shablonlar

Boshlash uchun, majburiy emas. SMS shablonlarida matn bo'sh turadi, foydalanuvchi ro'yxatdan tanlaydi.

| Shablon | Voqea va vaqt | Amal |
|---|---|---|
| Bog'lana olmadik | Bosqichga o'tganda, 5 daqiqadan keyin | SMS |
| Ikkinchi urinish | Bosqichga o'tganda, 2 kundan keyin | SMS |
| O'ylab turganga eslatma | Bosqichga o'tganda, 20 soatdan keyin | SMS |
| O'ylab turganga qo'ng'iroq | Bosqichga o'tganda, 2 kundan keyin | Vazifa |
| To'lov tasdig'i | Bosqichga o'tganda, 5 daqiqadan keyin | SMS, "Muhim SMS" |
| Tadbir eslatmasi | Tadbirdan 1 kun oldin, 11:00 | SMS, "Muhim SMS" |
| Tadbir suratlari | Tadbir tugagandan 4 kun keyin, 11:00. Kimga: to'lov qilgan ishtirokchilar | SMS, "Muhim SMS", 7.1-bo'lim |
| Yangi lidga qo'ng'iroq | Yaratilganda, darhol | Vazifa, muddati 1 ish soati |
| Qayta qo'ng'iroq | Bosqichga o'tganda, darhol | Vazifa, muddati keyingi ish kuni 11:00 |
| Bitim qotib qoldi | Bosqichga o'tganda, 4 kundan keyin | Xodimga xabar |
| Muvaffaqiyatsizga eslatma | Bosqichga o'tganda, 14 kundan keyin | SMS |
| Yopilganda tozalash | Bosqichga o'tganda, darhol | Ochiq vazifalarni yopish |

## 12. Baza uchun taklif

Bu taklif, mavjud sxemaga moslashtir.

- Voronka: `triggers_enabled` (mavjudlarida `false`, yangilarida `true`).
- Bosqich: `ask_call_result`.
- Triggerlar: voronka, bosqich (bo'sh bo'lsa hamma ochiq bosqichlar), nom, voqea turi va sozlamasi, kechikish soni va birligi, amal turi va sozlamasi, yoqilgan, tartib, arxivlangan.
- Navbat va tarix: trigger, bitim, voqea kaliti, bajarilish vaqti, holat (kutmoqda, bajarildi, o'tkazib yuborildi, bekor, xato, tekshirish kerak), sabab, urinishlar soni, natija. Trigger + bitim + voqea kaliti yagona.
- Bitimning bosqichga kirish yozuvi (vaqti bilan): kechikish va voqea kaliti shunga tayanadi.
- Qo'ng'iroq natijasi: bitim, bosqichga kirish, javob, kim, qachon, izoh, keyingi qo'ng'iroq vaqti.
- SMS matnlari: Eskiz ID, matn, holat, turi, narxi, tadbir yoki "Umumiy", oxirgi yangilanish.
- Mijoz: `sms_opt_out`.
- Tadbir: qisqa havola kodi (yagona), rasmlar turgan joy, ochilishlar soni.
- Navbat bitimga yoki tadbir ishtirokchisiga bog'lana olsin. Tadbir SMS'ida trigger + tadbir + telefon raqami yagona.
- O'zgarishlar jurnali.

## 13. Yozilmaydigan narsalar

- Trigger formasida shart yoki filtr maydoni.
- Telefoniya ma'lumotidan (ko'tardi, ko'tarmadi) avtomatik ishlaydigan trigger. Natijani faqat sotuvchi oynada tanlaydi.
- Ketma-ket zanjir yoki ssenariy quruvchi.
- Saytdagi har qanday o'zgarish. Qisqa havola ham ERP tomonida ishlaydi.

## 14. Ish tartibi

| Bosqich | Nima qilinadi |
|---|---|
| 0 | Kodni o'rganish, reja, tasdiq |
| 1 | Baza, navbat, triggerlar ekrani, erkin yig'ish, yoqish-o'chirish, vaqt tanlash, SMS tanlash, "Qayta aloqa" oynasi, tadbir suratlari havolasi (7.1), 5.3 dagi birinchi guruh amallari, himoya qoidalari, tarix, tayyor shablonlar |
| 2 | 5.3 dagi ikkinchi guruh amallari, shablon qilib saqlash, voronkalararo nusxalash |

- Alohida git branch'da ishla. 1-bosqichni kichik, alohida tekshiriladigan qismlarga bo'l.
- Asosiy (production) bazaga migratsiyani Oyatillo ruxsatisiz qo'llama.
- Kechikish hisobi, qayta tekshiruv, takrorlanmaslik va SMS chegaralari uchun avtomatik test yoz.
- "Sinov" nomli yangi voronkada tekshir.
- Har qismdan keyin yoz: nima qilindi, qanday tekshiriladi, nima qoldi.
- Noaniq joyda taxmin qilma, so'ra.

## 15. Qabul qilish tekshiruvi

Sinov faqat jamoa a'zolarining raqamlarida.

**Umumiy**

- [ ] "Biznes nonushta 12"da bosqich o'zgardi: trigger SMS yubormadi va vazifa ochmadi
- [ ] Bitta bosqichga shablonsiz uch xil trigger qo'yildi: uchalasi ishladi
- [ ] Bittasi o'chirildi: faqat o'sha to'xtadi. Qayta yoqilganda yangi voqealarga ishladi
- [ ] Umumiy tugma o'chirildi: navbatdagi SMS'lar ketmadi
- [ ] Sotuvchi trigger yaratdi, o'zgarish jurnalda ko'rindi
- [ ] 10 ta bitim birdan ko'chirildi: birorta SMS ketmadi

**Vaqt**

- [ ] "Darhol", "5 daqiqadan keyin" va "Boshqa vaqt: 1 soat" triggerlari o'z vaqtida ishladi
- [ ] "Boshqa vaqt"ga 2 kun yozildi: tarixda SMS ketadigan aniq sana va soat to'g'ri ko'rindi
- [ ] Bitim 5 daqiqa ichida orqaga qaytarildi: SMS ketmadi
- [ ] Vaqti kelmasdan bitim "To'lov"ga o'tdi: kutayotgan SMS ketmadi

**SMS**

- [ ] Ikki voronka, ikki tadbir: har mijozga o'z tadbirining SMS'i keldi
- [ ] Boshqa tadbirning matni tanlandi: ogohlantirish chiqdi
- [ ] Bitta raqamga bir kunda ikkinchi SMS: ertasi kuni 09:00 ga surildi
- [ ] Bitta bitimda 7-SMS: ketmadi, sababi tarixda. "Muhim SMS" esa ketdi
- [ ] Navbat ishchisi qayta ishga tushirildi: SMS ikki marta ketmadi

**"Qayta aloqa" oynasi**

- [ ] Sudralganda oyna chiqdi, Esc va tashqarini bosish yopmadi
- [ ] "Ko'tarmadi": 5 daqiqadan keyin SMS keldi, qayta qo'ng'iroq vazifasi ochildi
- [ ] "Keyinroq dedi": vaqt tanlanmaguncha saqlanmadi, SMS ketmadi, vazifa tanlangan vaqtga ochildi
- [ ] "Bekor qilish" bosildi yoki sahifa yopildi: bitim eski bosqichida qoldi
- [ ] "Ko'tarmadi"dan keyin kartada "Keyinroq dedi" tanlandi: navbatdagi SMS bekor bo'ldi

**Tadbir suratlari**

- [ ] Havola qo'yilgan: belgilangan kuni 11:00 da to'lov qilgan ishtirokchilarga SMS keldi
- [ ] Havola bo'sh: SMS ketmadi, mas'ulga xabar bordi. Havola qo'yilgach, keyingi 11:00 da ketdi
- [ ] Voronkada bitimi yo'q, lekin to'lagan ishtirokchiga ham SMS keldi. To'lamaganga kelmadi
- [ ] Bitta raqamga ikki o'rin yozilgan: bitta SMS keldi
- [ ] 3 kunlik tadbirda kun tugash sanasidan hisoblandi
- [ ] Rasmlardan oldin qisqa havola "Rasmlar tayyorlanmoqda" sahifasini, keyin rasmlarni ochdi

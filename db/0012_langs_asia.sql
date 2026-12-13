-- =====================================================================
-- CIM CRM — 0012: journey e-mails in Hindi, Indonesian, Chinese and Japanese (run after 0011)
-- =====================================================================
insert into crm.email_templates (key, lang, subject, body, cta) values
  ('welcome', 'hi', $t${brand} में आपका स्वागत है, {name}$t$, $t$हमें खुशी है कि आप {brand} से जुड़े।

आपका खाता तैयार है: साइन इन करें और चुनें कि आप क्या सीखना चाहते हैं। पहला पाठ मुफ़्त है, ताकि आप फ़ैसले से पहले आज़मा सकें।

किसी भी मदद के लिए, किसी भी पेज के नीचे सहायक बटन दबाएँ।$t$, $t$मेरे खाते पर जाएँ$t$),
  ('welcome', 'id', $t$Selamat datang di {brand}, {name}$t$, $t$Kami senang Anda bergabung dengan {brand}.

Akun Anda sudah siap: masuk dan pilih apa yang ingin Anda pelajari. Pelajaran pertama gratis, jadi Anda bisa mencoba sebelum memutuskan.

Jika butuh bantuan, gunakan tombol asisten di bagian bawah setiap halaman.$t$, $t$Buka akun saya$t$),
  ('welcome', 'zh', $t$欢迎加入 {brand}，{name}$t$, $t$很高兴你加入 {brand}。

你的账户已准备就绪：登录并选择你想学习的内容。第一节课免费，让你在决定之前先试一试。

如需帮助，请点击任意页面底部的助手按钮。$t$, $t$进入我的账户$t$),
  ('welcome', 'ja', $t${brand}へようこそ、{name}さん$t$, $t${brand}にご登録いただきありがとうございます。

アカウントの準備ができました。ログインして、学びたい内容を選んでください。最初のレッスンは無料なので、決める前にお試しいただけます。

お困りのときは、各ページ下部のアシスタントボタンをご利用ください。$t$, $t$マイアカウントへ$t$),
  ('trial_recap', 'hi', $t$“{course}” का आपका पहला पाठ कैसा रहा?$t$, $t$नमस्ते {name},

हमने देखा कि आपने “{course}” का पहला पाठ आज़माया। हमें उम्मीद है कि आपको पसंद आया।

बाकी कार्यक्रम आपके खाते में आपका इंतज़ार कर रहा है, साथ में एक अध्ययन सहायक जो हर पाठ का सार बताता है और आपके सवालों के जवाब देता है।$t$, $t$सीखना जारी रखें$t$),
  ('trial_recap', 'id', $t$Bagaimana pelajaran pertama Anda di “{course}”?$t$, $t$Halo {name},

Kami melihat Anda mencoba pelajaran pertama “{course}”. Semoga Anda menyukainya.

Sisa program menunggu di akun Anda, bersama asisten belajar yang merangkum setiap pelajaran dan menjawab pertanyaan Anda.$t$, $t$Lanjutkan belajar$t$),
  ('trial_recap', 'zh', $t$“{course}”的第一节课感觉如何？$t$, $t${name}，你好：

我们看到你试听了“{course}”的第一节课，希望你喜欢。

课程的其余部分正在你的账户中等你，还有一位学习助手为每节课做总结并回答你的问题。$t$, $t$继续学习$t$),
  ('trial_recap', 'ja', $t$「{course}」の最初のレッスンはいかがでしたか？$t$, $t${name}さん、こんにちは。

「{course}」の最初のレッスンをお試しいただいたようですね。気に入っていただけたなら幸いです。

プログラムの続きはアカウントでお待ちしています。各レッスンを要約し、質問に答える学習アシスタントも一緒です。$t$, $t$学習を続ける$t$),
  ('what_next', 'hi', $t$“{course}” में आपका अगला कदम$t$, $t$नमस्ते {name},

अगर “{course}” आपके लिए सही है, तो आप अभी पूरा कार्यक्रम खोल सकते हैं और एक बार में या, जहाँ उपलब्ध हो, मासिक किश्तों में भुगतान कर सकते हैं।

हमारी भुगतान और रिफ़ंड नीति के अनुसार आपको 14 दिनों की रिफ़ंड गारंटी भी मिलती है।$t$, $t$पूरा कार्यक्रम खोलें$t$),
  ('what_next', 'id', $t$Langkah Anda berikutnya di “{course}”$t$, $t$Halo {name},

Jika “{course}” cocok untuk Anda, Anda bisa membuka program lengkap sekarang dan membayar sekaligus, atau dengan cicilan bulanan bila tersedia.

Anda juga dilindungi jaminan pengembalian dana 14 hari sesuai kebijakan pembayaran dan pengembalian dana kami.$t$, $t$Buka program lengkap$t$),
  ('what_next', 'zh', $t$你在“{course}”中的下一步$t$, $t${name}，你好：

如果“{course}”适合你，你现在就可以开通完整课程，一次性付款，或在提供时选择按月分期。

根据我们的付款与退款政策，你还享有 14 天退款保障。$t$, $t$开通完整课程$t$),
  ('what_next', 'ja', $t$「{course}」での次のステップ$t$, $t${name}さん、こんにちは。

「{course}」が合っていると感じたら、今すぐプログラム全体を開放できます。一括払い、または対象の場合は月々の分割払いが可能です。

お支払い・返金ポリシーに基づく14日間の返金保証もあります。$t$, $t$プログラム全体を開く$t$),
  ('offer', 'hi', $t$“{course}” में आपकी जगह अब भी सुरक्षित है$t$, $t$नमस्ते {name},

“{course}” आज़माए हुए एक सप्ताह हो गया है। आपकी प्रगति सहेजी हुई है, और आप जब चाहें वहीं से जारी रख सकते हैं जहाँ रुके थे।

फ़ैसले से पहले कोई सवाल हो तो साइट पर सहायक से पूछें, वह तुरंत जवाब देगा।$t$, $t$जहाँ रुका था वहीं से जारी रखें$t$),
  ('offer', 'id', $t$Tempat Anda di “{course}” masih tersimpan$t$, $t$Halo {name},

Sudah seminggu sejak Anda mencoba “{course}”. Kemajuan Anda tersimpan, dan Anda bisa melanjutkan dari tempat terakhir kapan saja.

Jika ada pertanyaan sebelum memutuskan, tanyakan kepada asisten di situs dan ia akan langsung menjawab.$t$, $t$Lanjutkan dari terakhir$t$),
  ('offer', 'zh', $t$你在“{course}”中的进度仍为你保留$t$, $t${name}，你好：

距离你试听“{course}”已经一周了。你的进度已保存，随时可以从上次停下的地方继续。

如果在决定之前有任何问题，可以问问网站上的助手，它会立即回答。$t$, $t$从上次的位置继续$t$),
  ('offer', 'ja', $t$「{course}」のあなたの席はまだ確保されています$t$, $t${name}さん、こんにちは。

「{course}」をお試しいただいてから1週間が経ちました。進捗は保存されているので、いつでも続きから再開できます。

決める前に質問があれば、サイトのアシスタントに聞いてください。すぐにお答えします。$t$, $t$続きから再開する$t$),
  ('we_miss_you', 'hi', $t$“{course}” में हम आपको याद कर रहे हैं$t$, $t$नमस्ते {name},

एक सप्ताह से आप “{course}” में नहीं दिखे। आज सिर्फ़ दस मिनट भी आपको सही राह पर रखेंगे।

अगर कोई पाठ कठिन है या कुछ काम नहीं कर रहा, तो साइट पर सहायक को लिखें, हम मदद करेंगे।$t$, $t$अपने पाठ पर लौटें$t$),
  ('we_miss_you', 'id', $t$Kami merindukan Anda di “{course}”$t$, $t$Halo {name},

Sudah seminggu kami tidak melihat Anda di “{course}”. Sepuluh menit hari ini pun membuat Anda tetap di jalur.

Jika ada pelajaran yang sulit atau sesuatu tidak berfungsi, tulis ke asisten di situs dan kami akan membantu.$t$, $t$Kembali ke pelajaran$t$),
  ('we_miss_you', 'zh', $t$我们在“{course}”等你回来$t$, $t${name}，你好：

你已经一周没有学习“{course}”了。今天哪怕只学十分钟，也能让你保持节奏。

如果某节课有难度或遇到技术问题，请写信给网站上的助手，我们会帮你。$t$, $t$回到我的课程$t$),
  ('we_miss_you', 'ja', $t$「{course}」でお待ちしています$t$, $t${name}さん、こんにちは。

1週間「{course}」でお見かけしていません。今日10分だけでも、学習のペースを保てます。

レッスンが難しい、または何かが動かない場合は、サイトのアシスタントにご連絡ください。お手伝いします。$t$, $t$レッスンに戻る$t$),
  ('exam_ready', 'hi', $t$आपने “{course}” पूरा कर लिया: परीक्षा आपका इंतज़ार कर रही है$t$, $t$शाबाश, {name}!

आपने “{course}” के सभी पाठ पूरे कर लिए। अगला कदम अंतिम परीक्षा है, फिर आपका प्रमाणपत्र।

सुझाव: शुरू करने से पहले मुख्य बातें दोहराने और खुद को परखने के लिए अध्ययन सहायक का उपयोग करें।$t$, $t$परीक्षा शुरू करें$t$),
  ('exam_ready', 'id', $t$Anda menyelesaikan “{course}”: ujian menanti$t$, $t$Kerja bagus, {name}!

Anda telah menyelesaikan semua pelajaran “{course}”. Langkah berikutnya adalah ujian akhir, lalu sertifikat Anda.

Tips: gunakan asisten belajar untuk mengulang poin-poin penting dan menguji diri sebelum mulai.$t$, $t$Mulai ujian$t$),
  ('exam_ready', 'zh', $t$你已完成“{course}”：考试在等你$t$, $t$做得好，{name}！

你已完成“{course}”的全部课程。下一步是期末考试，然后就是你的证书。

小提示：开始前用学习助手复习要点并自测一下。$t$, $t$开始考试$t$),
  ('exam_ready', 'ja', $t$「{course}」を修了しました：試験が待っています$t$, $t$よく頑張りましたね、{name}さん！

「{course}」のすべてのレッスンを修了しました。次は最終試験、そして修了証です。

ヒント：始める前に学習アシスタントで要点を復習し、自分を試してみましょう。$t$, $t$試験を始める$t$),
  ('congrats', 'hi', $t$बधाई हो, {name}! “{course}” का आपका प्रमाणपत्र तैयार है$t$, $t$इस उपलब्धि पर बधाई!

“{course}” का आपका प्रमाणपत्र जारी हो गया है। आप इसे अपने खाते से डाउनलोड और साझा कर सकते हैं, और इसका अपना सत्यापन लिंक है।

हमें आप पर गर्व है और आपके अगले कदम के लिए शुभकामनाएँ।$t$, $t$मेरा प्रमाणपत्र$t$),
  ('congrats', 'id', $t$Selamat, {name}! Sertifikat “{course}” Anda sudah siap$t$, $t$Selamat atas pencapaian ini!

Sertifikat Anda untuk “{course}” telah diterbitkan. Anda bisa mengunduh dan membagikannya dari akun Anda, dan sertifikat itu memiliki tautan verifikasi sendiri.

Kami bangga pada Anda dan mendoakan kesuksesan di langkah berikutnya.$t$, $t$Sertifikat saya$t$),
  ('congrats', 'zh', $t$恭喜你，{name}！你的“{course}”证书已就绪$t$, $t$恭喜你取得这一成就！

你的“{course}”证书已经颁发。你可以在账户中下载和分享，它还有专属的验证链接。

我们为你骄傲，祝你下一步一切顺利。$t$, $t$我的证书$t$),
  ('congrats', 'ja', $t$おめでとうございます、{name}さん！「{course}」の修了証ができました$t$, $t$修了おめでとうございます！

「{course}」の修了証が発行されました。アカウントからダウンロード・共有でき、専用の確認リンクもあります。

あなたを誇りに思い、次のステップでのご活躍をお祈りします。$t$, $t$私の修了証$t$),
  ('review_request', 'hi', $t$“{course}” आपको कैसा लगा?$t$, $t$नमस्ते {name},

क्या आप हमें बताएँगे कि “{course}” आपको कैसा लगा? आपकी समीक्षा दूसरे विद्यार्थियों को चुनने में और हमें बेहतर बनने में मदद करती है।

इसमें आपके खाते के कार्यक्रम पेज से एक मिनट लगता है।$t$, $t$समीक्षा लिखें$t$),
  ('review_request', 'id', $t$Bagaimana pendapat Anda tentang “{course}”?$t$, $t$Halo {name},

Maukah Anda memberi tahu kami pendapat Anda tentang “{course}”? Ulasan Anda membantu pelajar lain memilih dan membantu kami menjadi lebih baik.

Hanya butuh satu menit dari halaman program di akun Anda.$t$, $t$Tulis ulasan$t$),
  ('review_request', 'zh', $t$你觉得“{course}”怎么样？$t$, $t${name}，你好：

愿意告诉我们你对“{course}”的看法吗？你的评价能帮助其他学员做选择，也帮助我们改进。

只需在账户的课程页面花一分钟。$t$, $t$写评价$t$),
  ('review_request', 'ja', $t$「{course}」はいかがでしたか？$t$, $t${name}さん、こんにちは。

「{course}」のご感想をお聞かせいただけますか？レビューは他の受講者の選択に役立ち、私たちの改善にもつながります。

アカウントのプログラムページから1分で完了します。$t$, $t$レビューを書く$t$),
  ('expiry_notice', 'hi', $t$“{course}” में {days} दिन बाकी हैं$t$, $t$नमस्ते {name},

“{course}” तक आपकी पहुँच {days} दिनों में समाप्त हो जाएगी। बचे हुए पाठ पूरे करने, परीक्षा देने और प्रमाणपत्र पाने का यह अच्छा समय है।

योजना बनाने में मदद चाहिए तो साइट पर सहायक को लिखें।$t$, $t$अभी जारी रखें$t$),
  ('expiry_notice', 'id', $t$Tersisa {days} hari di “{course}”$t$, $t$Halo {name},

Akses Anda ke “{course}” berakhir dalam {days} hari. Ini waktu yang tepat untuk menyelesaikan pelajaran yang tersisa, mengikuti ujian, dan mendapatkan sertifikat.

Jika butuh bantuan menyusun rencana, tulis ke asisten di situs.$t$, $t$Lanjutkan sekarang$t$),
  ('expiry_notice', 'zh', $t$“{course}”还剩 {days} 天$t$, $t${name}，你好：

你对“{course}”的访问权限将在 {days} 天后到期。现在正是完成剩余课程、参加考试并获得证书的好时机。

如需帮助安排学习计划，请写信给网站上的助手。$t$, $t$立即继续$t$),
  ('expiry_notice', 'ja', $t$「{course}」の残りは{days}日です$t$, $t${name}さん、こんにちは。

「{course}」へのアクセスはあと{days}日で終了します。残りのレッスンを終え、試験を受けて修了証を取得する絶好の機会です。

計画づくりのお手伝いが必要なら、サイトのアシスタントにご連絡ください。$t$, $t$今すぐ続ける$t$),
  ('card_failed', 'hi', $t$आपका पिछला भुगतान पूरा नहीं हुआ$t$, $t$नमस्ते {name},

हम आपका पिछला भुगतान नहीं ले सके। Stripe अपने आप फिर से कोशिश करेगा, लेकिन भुगतान पूरा होने तक पाठों तक पहुँच रुकी रहेगी।

कृपया जाँचें कि आपका कार्ड वैध है और उसमें पर्याप्त राशि है, या अपने खाते में भुगतान का तरीका अपडेट करें।$t$, $t$मेरा खाता$t$),
  ('card_failed', 'id', $t$Pembayaran terakhir Anda tidak berhasil$t$, $t$Halo {name},

Kami tidak dapat menagih pembayaran terakhir Anda. Stripe akan mencoba lagi secara otomatis, tetapi akses ke pelajaran dijeda sampai pembayaran berhasil.

Pastikan kartu Anda masih berlaku dan saldonya cukup, atau perbarui metode pembayaran di akun Anda.$t$, $t$Akun saya$t$),
  ('card_failed', 'zh', $t$你最近一次付款未成功$t$, $t${name}，你好：

我们未能收取你最近一次的付款。Stripe 会自动重试，但在付款成功之前，课程访问将暂停。

请确认你的银行卡有效且余额充足，或在账户中更新付款方式。$t$, $t$我的账户$t$),
  ('card_failed', 'ja', $t$前回のお支払いが完了しませんでした$t$, $t${name}さん、こんにちは。

前回のお支払いを処理できませんでした。Stripeが自動的に再試行しますが、お支払いが完了するまでレッスンへのアクセスは一時停止されます。

カードが有効で残高が十分かご確認いただくか、アカウントでお支払い方法を更新してください。$t$, $t$マイアカウント$t$),
  ('card_failed_2', 'hi', $t$याद दिलाना: आपका भुगतान अभी भी लंबित है$t$, $t$नमस्ते {name},

आपका भुगतान अभी भी लंबित है, और पाठों तक पहुँच रुकी हुई है।

भुगतान पूरा होते ही सब पहले जैसा हो जाएगा और आपकी प्रगति सहेजी हुई है। मदद चाहिए तो साइट पर सहायक को लिखें।$t$, $t$मेरा खाता$t$),
  ('card_failed_2', 'id', $t$Pengingat: pembayaran Anda masih tertunda$t$, $t$Halo {name},

Pembayaran Anda masih tertunda, dan akses ke pelajaran dijeda.

Begitu pembayaran berhasil, semuanya kembali seperti semula dan kemajuan Anda tetap tersimpan. Jika butuh bantuan, tulis ke asisten di situs.$t$, $t$Akun saya$t$),
  ('card_failed_2', 'zh', $t$提醒：你的付款仍未完成$t$, $t${name}，你好：

你的付款仍未完成，课程访问已暂停。

付款一旦成功，一切都会恢复，你的进度也已保存。如需帮助，请写信给网站上的助手。$t$, $t$我的账户$t$),
  ('card_failed_2', 'ja', $t$お知らせ：お支払いがまだ完了していません$t$, $t${name}さん、こんにちは。

お支払いがまだ完了しておらず、レッスンへのアクセスは一時停止中です。

お支払いが完了すればすべて元どおりになり、進捗も保存されています。お困りの場合はサイトのアシスタントにご連絡ください。$t$, $t$マイアカウント$t$),
  ('checkout_help', 'hi', $t$क्या “{course}” के भुगतान में कोई रुकावट आई?$t$, $t$नमस्ते {name},

आपने “{course}” का भुगतान शुरू किया था पर पूरा नहीं किया। अगर कोई रुकावट आई (कार्ड, मुद्रा, किश्तें), तो साइट पर सहायक तुरंत मदद कर सकता है।

आपकी जगह सुरक्षित है: जब भी तैयार हों, अपने खाते से भुगतान पूरा कर सकते हैं।$t$, $t$मेरा भुगतान पूरा करें$t$),
  ('checkout_help', 'id', $t$Ada yang menghentikan pembayaran “{course}”?$t$, $t$Halo {name},

Anda mulai membayar “{course}” tetapi belum menyelesaikannya. Jika ada kendala (kartu, mata uang, cicilan), asisten di situs bisa langsung membantu.

Tempat Anda tersimpan: Anda bisa menyelesaikan pembayaran dari akun kapan pun siap.$t$, $t$Selesaikan pembayaran saya$t$),
  ('checkout_help', 'zh', $t$“{course}”的付款遇到问题了吗？$t$, $t${name}，你好：

你开始为“{course}”付款，但还没有完成。如果遇到了问题（银行卡、币种、分期），网站上的助手可以立即帮你。

你的位置已为你保留：准备好后随时可在账户中完成付款。$t$, $t$完成付款$t$),
  ('checkout_help', 'ja', $t$「{course}」のお支払いで何か問題がありましたか？$t$, $t${name}さん、こんにちは。

「{course}」のお支払いを始めましたが、まだ完了していません。カード、通貨、分割払いなどでお困りの場合は、サイトのアシスタントがすぐにお手伝いします。

席は確保されています。準備ができたら、いつでもアカウントからお支払いを完了できます。$t$, $t$お支払いを完了する$t$),
  ('checkout_reminder', 'hi', $t$“{course}” अब भी आपका इंतज़ार कर रहा है$t$, $t$नमस्ते {name},

एक छोटा-सा याद दिलाना: “{course}” का आपका भुगतान पूरा नहीं हुआ, इसलिए कार्यक्रम अभी खुला नहीं है।

आप हमारी 14 दिनों की रिफ़ंड नीति के दायरे में हैं, और फ़ैसले से पहले साइट पर सहायक से कुछ भी पूछ सकते हैं।$t$, $t$“{course}” खोलें$t$),
  ('checkout_reminder', 'id', $t$“{course}” masih menunggu Anda$t$, $t$Halo {name},

Pengingat singkat: pembayaran Anda untuk “{course}” belum selesai, jadi program belum terbuka.

Anda dilindungi kebijakan pengembalian dana 14 hari kami, dan Anda bisa menanyakan apa saja kepada asisten di situs sebelum memutuskan.$t$, $t$Buka “{course}”$t$),
  ('checkout_reminder', 'zh', $t$“{course}”仍在等你$t$, $t${name}，你好：

温馨提醒：你为“{course}”的付款尚未完成，因此课程还没有开通。

你享有我们的 14 天退款政策，决定之前也可以向网站上的助手询问任何问题。$t$, $t$开通“{course}”$t$),
  ('checkout_reminder', 'ja', $t$「{course}」はまだあなたを待っています$t$, $t${name}さん、こんにちは。

簡単なお知らせです。「{course}」のお支払いが完了していないため、プログラムはまだ開いていません。

14日間の返金ポリシーが適用されます。決める前に、サイトのアシスタントに何でも質問できます。$t$, $t$「{course}」を開く$t$)
on conflict (key, lang) do update set subject = excluded.subject, body = excluded.body, cta = excluded.cta;

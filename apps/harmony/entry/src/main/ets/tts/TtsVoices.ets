// 朗读音色表（与 iOS / 桌面端 TTS.swift 保持一致，由脚本从 TTS.swift 生成）
// 鸿蒙 P0 不含 mili 端侧离线模型，因此音色表只含 Edge / 思必驰两个在线引擎。

export class TTSVoice {
  id: string;
  name: string;
  group: string;
  speed: string;

  constructor(id: string, name: string, group: string, speed: string = '0.9') {
    this.id = id;
    this.name = name;
    this.group = group;
    this.speed = speed;
  }
}

const EDGE_VOICES: TTSVoice[] = [
  new TTSVoice('zh-CN-XiaoxiaoNeural', '晓晓 温柔', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaoyiNeural', '晓伊 活泼', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaochenNeural', '晓辰 自然', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaohanNeural', '晓涵 知性', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaomoNeural', '晓墨 温暖', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaoqiuNeural', '晓秋 成熟', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaoruiNeural', '晓睿 知性', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaoxuanNeural', '晓萱 清新', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaomengNeural', '晓梦 梦幻', '女声', '0.9'),
  new TTSVoice('zh-CN-XiaoyanNeural', '晓颜 柔美', '女声', '0.9'),
  new TTSVoice('zh-CN-YunxiNeural', '云希 阳光', '男声', '0.9'),
  new TTSVoice('zh-CN-YunyangNeural', '云扬 播报', '男声', '0.9'),
  new TTSVoice('zh-CN-YunjianNeural', '云健 稳重', '男声', '0.9'),
  new TTSVoice('zh-CN-YunhaoNeural', '云皓 豪迈', '男声', '0.9'),
  new TTSVoice('zh-CN-YunxiaNeural', '云夏 热情', '男声', '0.9'),
  new TTSVoice('zh-CN-YunyeNeural', '云野 野性', '男声', '0.9'),
  new TTSVoice('zh-CN-YunzeNeural', '云泽 深沉', '男声', '0.9'),
  new TTSVoice('zh-CN-YunfengNeural', '云枫 磁性', '男声', '0.9'),
  new TTSVoice('zh-CN-liaoning-XiaobeiNeural', '晓北 东北话', '方言', '0.9'),
  new TTSVoice('zh-CN-shaanxi-XiaoniNeural', '晓妮 陕西话', '方言', '0.9'),
  new TTSVoice('zh-HK-HiuGaaiNeural', '曉佳 粤语', '方言', '0.9'),
  new TTSVoice('zh-HK-WanLungNeural', '雲龍 粤语', '方言', '0.9'),
  new TTSVoice('zh-TW-HsiaoChenNeural', '曉臻 台湾腔', '方言', '0.9'),
  new TTSVoice('zh-TW-YunJheNeural', '雲哲 台湾腔', '方言', '0.9'),
];

const SIBICHI_VOICES: TTSVoice[] = [
  new TTSVoice('yukaimp', '俞师 精品', '男声', '0.9'),
  new TTSVoice('jlshimp', '季师 精品', '男声', '0.9'),
  new TTSVoice('wjianm_xsheng', '小江 精品', '男声', '0.8'),
  new TTSVoice('tzruimp', '小睿 精品', '男声', '0.9'),
  new TTSVoice('xizhefp', '行者 精品', '男声', '0.9'),
  new TTSVoice('feyinfp', '风吟 精品', '男声', '0.9'),
  new TTSVoice('xijunm', '小军 严肃', '男声', '0.9'),
  new TTSVoice('xijunma', '小军 温和', '男声', '0.9'),
  new TTSVoice('gdgm', '纲叔 沉稳', '男声', '0.9'),
  new TTSVoice('yukaim_all', '老师 磁性', '男声', '0.9'),
  new TTSVoice('zxcm', '星哥 幽默', '男声', '0.9'),
  new TTSVoice('zxcmp', '星哥 风趣', '男声', '0.9'),
  new TTSVoice('geyoump', '葛爷 淡定', '男声', '0.9'),
  new TTSVoice('geyou', '葛爷 风趣', '男声', '0.9'),
  new TTSVoice('qiumum_0gushi', '秋木 故事', '男声', '0.9'),
  new TTSVoice('kaolam_diantai', '考拉 电台', '男声', '1.0'),
  new TTSVoice('gdfanf_natong', '方方 标准', '男声', '0.9'),
  new TTSVoice('cyangf', '初阳 标准', '男声', '0.9'),
  new TTSVoice('cyangfp', '初阳 精品', '男声', '0.9'),
  new TTSVoice('lucyfa', '小浩 标准', '男声', '0.9'),
  new TTSVoice('tangtang_boyfp', '堂堂 童音', '童声 / 外语', '0.9'),
  new TTSVoice('gdfanf_boy', '方方 男童', '童声 / 外语', '0.8'),
  new TTSVoice('brettmp', 'BRETT 英文', '童声 / 外语', '0.9'),
  new TTSVoice('madoufp_wenrou', '麻豆 温柔', '女声', '0.9'),
  new TTSVoice('aningfp', '安宁 精品', '女声', '1.0'),
  new TTSVoice('jjingfp', '晶晶 知性', '女声', '0.9'),
  new TTSVoice('jjingf', '晶晶 知性 2', '女声', '0.9'),
  new TTSVoice('gqlanfp', '小兰 温柔', '女声', '0.9'),
  new TTSVoice('gqlanf', '小兰 温柔 2', '女声', '0.9'),
  new TTSVoice('xjingfp', '小静 甜美', '女声', '0.9'),
  new TTSVoice('xjingf', '小静 飘逸', '女声', '0.9'),
  new TTSVoice('xmguof', '婷婷 甜美', '女声', '0.9'),
  new TTSVoice('xmamif', '小咪 甜美', '女声', '0.9'),
  new TTSVoice('zhilingfp', '小玲 甜美', '女声', '0.9'),
  new TTSVoice('zhilingfp_huankuai', '小玲 欢快', '女声', '0.9'),
  new TTSVoice('luyaof', '瑶瑶 标准', '女声', '0.9'),
  new TTSVoice('kaolaf', '考拉 清纯', '女声', '0.9'),
  new TTSVoice('feyinf', '风吟 传统', '女声', '0.8'),
  new TTSVoice('xiyaof', '小妖 传统', '女声', '0.9'),
  new TTSVoice('xiyaof_qingxin', '小妖 清新', '女声', '0.9'),
  new TTSVoice('hyanif', '小妮 邻家', '女声', '0.9'),
  new TTSVoice('smjief', '小洁 清亮', '女声', '0.9'),
  new TTSVoice('anonyf', '小佚 平和', '女声', '0.9'),
  new TTSVoice('qianranf', '然然 可爱', '女声', '0.9'),
  new TTSVoice('linbafp_qingxin', '零八 清新', '女声', '0.9'),
  new TTSVoice('zzhuaf', '砖砖 故事', '女声', '0.9'),
  new TTSVoice('juyinf_guigushi', '绝音 恐怖（慢速）', '女声', '0.6'),
  new TTSVoice('lili1f_shangwu', '璃璃 商务', '播报 / 客服', '0.9'),
  new TTSVoice('lili1f_yubo', '璃璃 娱报', '播报 / 客服', '0.9'),
  new TTSVoice('lili1f_diantai', '璃璃 电台', '播报 / 客服', '0.9'),
  new TTSVoice('juan1f', '小美 客服', '播报 / 客服', '0.9'),
  new TTSVoice('xijiufp', '小九 客服', '播报 / 客服', '0.9'),
  new TTSVoice('gdfanfp', '芳芳 客服', '播报 / 客服', '0.9'),
  new TTSVoice('madoufp_yubo', '麻豆 娱播', '播报 / 客服', '0.9'),
  new TTSVoice('yaayif', '阿姨 标准', '播报 / 客服', '0.8'),
  new TTSVoice('lzliafp', '连连 可爱', '播报 / 客服', '0.9'),
  new TTSVoice('zzherf', '株儿 传统', '传统 / 其他', '0.9'),
  new TTSVoice('lanyuf', '蓝雨 传统', '传统 / 其他', '0.9'),
  new TTSVoice('xbekef', '贝壳 传统', '传统 / 其他', '0.9'),
  new TTSVoice('hchunf_ctn', '何春 粤语', '方言', '0.9'),
  new TTSVoice('lunaif_ctn', '晓健 粤语', '方言', '0.9'),
  new TTSVoice('yezi1f_csh', '叶子 上海话', '方言', '0.9'),
  new TTSVoice('dayaof_csd', '大瑶 山东话', '方言', '0.9'),
  new TTSVoice('wqingf_csn', '文卿 四川话', '方言', '0.9'),
  new TTSVoice('ppangf_csn', '胖胖 四川话', '方言', '0.9'),
  new TTSVoice('xizhuf_cyu', '木兰 河南话', '方言', '0.9'),
  new TTSVoice('xjingf_cdb', '翠花 东北话', '方言', '1.0'),
  new TTSVoice('qfyanf_cmn', '风颜 闽南话', '方言', '0.9'),
];

export class TTSVoices {
  static edgeDefault: string = '晓晓 温柔';
  static sibichiDefault: string = '麻豆 温柔';

  static edge(): TTSVoice[] {
    return EDGE_VOICES;
  }

  static sibichi(): TTSVoice[] {
    return SIBICHI_VOICES;
  }

  static voices(engine: string): TTSVoice[] {
    if (engine === 'edge') {
      return EDGE_VOICES;
    }
    if (engine === 'sibichi') {
      return SIBICHI_VOICES;
    }
    return [];
  }

  static defaultVoiceName(engine: string): string {
    if (engine === 'edge') {
      return TTSVoices.edgeDefault;
    }
    return TTSVoices.sibichiDefault;
  }

  static voice(engine: string, name: string): TTSVoice | null {
    const list = TTSVoices.voices(engine);
    const def = TTSVoices.defaultVoiceName(engine);
    for (let i = 0; i < list.length; i++) {
      if (list[i].name === name) {
        return list[i];
      }
    }
    for (let i = 0; i < list.length; i++) {
      if (list[i].name === def) {
        return list[i];
      }
    }
    return list.length > 0 ? list[0] : null;
  }

  static engineName(id: string): string {
    if (id === 'edge') {
      return '微软 Edge 朗读';
    }
    if (id === 'sibichi') {
      return '思必驰 AI 朗读';
    }
    if (id === 'mili') {
      return 'mili 离线朗读';
    }
    return '系统离线朗读';
  }
}

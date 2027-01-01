// 阅读主题（与 iOS / 桌面端一致）

export class ReadingTheme {
  id: number;
  name: string;
  bg: string;
  fg: string;

  constructor(id: number, name: string, bg: string, fg: string) {
    this.id = id;
    this.name = name;
    this.bg = bg;
    this.fg = fg;
  }
}

export const READING_THEMES: ReadingTheme[] = [
  new ReadingTheme(0, '纸白', '#FAFAF8', '#1F2328'),
  new ReadingTheme(1, '护眼', '#C9E6CD', '#22301F'),
  new ReadingTheme(2, '米黄', '#F4E9D3', '#453A2A'),
  new ReadingTheme(3, '夜间', '#1B1E23', '#B9C0CB'),
  new ReadingTheme(4, '纯黑', '#000000', '#9AA0A6')
];

export function themeOf(idx: number): ReadingTheme {
  let i = Math.floor(idx);
  if (i < 0) {
    i = 0;
  }
  if (i >= READING_THEMES.length) {
    i = READING_THEMES.length - 1;
  }
  return READING_THEMES[i];
}

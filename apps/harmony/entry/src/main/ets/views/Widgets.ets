// 通用小组件：封面 / 标签 / 空状态 / 加载行 / 自绘弹窗（替代系统弹窗）

/** 把 #RRGGBB 颜色加上透明度（ArkUI 为 #AARRGGBB） */
export function alphaColor(hex: string, alphaHex: string): string {
  return '#' + alphaHex + hex.substring(1);
}

export const COLOR_BRAND: string = '#0C7FD9';
export const COLOR_BRAND_SOFT: string = '#E7F2FC';
export const COLOR_BG: string = '#F4F5F7';
export const COLOR_CARD: string = '#FFFFFF';
export const COLOR_TEXT: string = '#1B1F24';
export const COLOR_SUB: string = '#6B7280';
export const COLOR_FAINT: string = '#9AA3AE';
export const COLOR_LINE: string = '#E6E8EC';
export const COLOR_DANGER: string = '#E5484D';
export const COLOR_OK: string = '#18A058';
export const COLOR_WARN: string = '#E8912D';

@Component
export struct CoverBox {
  @Prop url: string = '';
  @Prop radius: number = 8;
  @State failed: boolean = false;

  build() {
    Stack() {
      if (this.url.length > 0 && !this.failed) {
        Image(this.url)
          .width('100%')
          .height('100%')
          .objectFit(ImageFit.Cover)
          .onError(() => {
            this.failed = true;
          })
      } else {
        Text('书')
          .fontSize(22)
          .fontWeight(FontWeight.Medium)
          .fontColor('#A9B4C2')
      }
    }
    .width('100%')
    .aspectRatio(0.75)
    .backgroundColor('#E8ECF2')
    .borderRadius(this.radius)
    .clip(true)
  }
}

@Component
export struct TagChip {
  @Prop text: string = '';
  @Prop color: string = COLOR_BRAND;

  build() {
    Text(this.text)
      .fontSize(11)
      .fontWeight(FontWeight.Medium)
      .fontColor(this.color)
      .padding({ left: 7, right: 7, top: 3, bottom: 3 })
      .backgroundColor(alphaColor(this.color, '1A'))
      .borderRadius(10)
      .maxLines(1)
  }
}

@Component
export struct LoadingRow {
  @Prop text: string = '加载中…';

  build() {
    Row({ space: 10 }) {
      LoadingProgress().width(22).height(22).color(COLOR_BRAND)
      Text(this.text).fontSize(13).fontColor(COLOR_SUB)
    }
    .width('100%')
    .justifyContent(FlexAlign.Center)
    .padding({ top: 20, bottom: 20 })
  }
}

@Component
export struct EmptyState {
  @Prop glyph: string = '书';
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop actionTitle: string = '';
  onAction: () => void = () => {
  };

  build() {
    Column({ space: 12 }) {
      Stack() {
        Text(this.glyph).fontSize(26).fontWeight(FontWeight.Medium).fontColor(COLOR_FAINT)
      }
      .width(64)
      .height(64)
      .borderRadius(32)
      .backgroundColor('#ECEFF3')

      Text(this.title).fontSize(17).fontWeight(FontWeight.Medium).fontColor(COLOR_TEXT)
      Text(this.message)
        .fontSize(13)
        .fontColor(COLOR_SUB)
        .textAlign(TextAlign.Center)
        .lineHeight(20)
        .padding({ left: 34, right: 34 })

      if (this.actionTitle.length > 0) {
        Button(this.actionTitle, { type: ButtonType.Capsule })
          .fontSize(14)
          .fontWeight(FontWeight.Medium)
          .fontColor('#FFFFFF')
          .backgroundColor(COLOR_BRAND)
          .height(38)
          .padding({ left: 22, right: 22 })
          .margin({ top: 6 })
          .onClick(() => {
            this.onAction();
          })
      }
    }
    .width('100%')
    .layoutWeight(1)
    .justifyContent(FlexAlign.Center)
    .padding({ bottom: 40 })
  }
}

/** 应用内统一风格的弹窗：暗色遮罩 + 白色圆角卡片 + 并排胶囊按钮；点遮罩等同取消 */
@Component
export struct AppDialog {
  @Prop title: string = '';
  @Prop message: string = '';
  @Prop cancelText: string = '';
  @Prop okText: string = '好';
  @Prop danger: boolean = false;
  onCancel: () => void = () => {
  };
  onOk: () => void = () => {
  };

  build() {
    Stack() {
      Column({ space: 0 }) {
        Text(this.title)
          .fontSize(17)
          .fontWeight(FontWeight.Bold)
          .fontColor(COLOR_TEXT)
          .width('100%')
        if (this.message.length > 0) {
          Text(this.message)
            .fontSize(14)
            .fontColor(COLOR_SUB)
            .lineHeight(21)
            .margin({ top: 10 })
            .width('100%')
        }
        Row({ space: 10 }) {
          if (this.cancelText.length > 0) {
            Button(this.cancelText, { type: ButtonType.Normal })
              .fontSize(15)
              .fontWeight(FontWeight.Medium)
              .fontColor('#3A4A5A')
              .backgroundColor('#F1F4F8')
              .borderRadius(14)
              .height(46)
              .layoutWeight(1)
              .onClick(() => {
                this.onCancel();
              })
          }
          Button(this.okText, { type: ButtonType.Normal })
            .fontSize(15)
            .fontWeight(FontWeight.Medium)
            .fontColor('#FFFFFF')
            .backgroundColor(this.danger ? COLOR_DANGER : COLOR_BRAND)
            .borderRadius(14)
            .height(46)
            .layoutWeight(1)
            .onClick(() => {
              this.onOk();
            })
        }
        .width('100%')
        .margin({ top: 22 })
      }
      .padding({ left: 22, right: 22, top: 22, bottom: 18 })
      .width('84%')
      .constraintSize({ maxWidth: 340 })
      .alignItems(HorizontalAlign.Start)
      .backgroundColor('#FFFFFF')
      .borderRadius(22)
      .shadow({ radius: 24, color: '#33000000', offsetX: 0, offsetY: 10 })
      .onClick(() => {
        // 吞掉卡片内空白处点击，避免关闭
      })
    }
    .width('100%')
    .height('100%')
    .backgroundColor('#6B000000')
    .justifyContent(FlexAlign.Center)
    .alignContent(Alignment.Center)
    .onClick(() => {
      if (this.cancelText.length > 0) {
        this.onCancel();
      }
    })
  }
}

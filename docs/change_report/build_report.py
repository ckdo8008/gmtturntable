from pathlib import Path
from docx import Document
from docx.shared import Mm, Pt, RGBColor
from docx.enum.text import WD_ALIGN_PARAGRAPH
from docx.enum.table import WD_TABLE_ALIGNMENT, WD_CELL_VERTICAL_ALIGNMENT
from docx.oxml import OxmlElement
from docx.oxml.ns import qn
from PIL import Image

ROOT = Path(__file__).resolve().parent
ASSETS = ROOT / 'assets'
OUTPUT = ROOT / 'GMTTurntable_변경보고서.docx'

for name, box, target in [
    ('initial.png', (0, 35, 1200, 865), 'home_crop.png'),
    ('initial.png', (0, 1895, 1200, 1978), 'rpm_buttons.png'),
    ('settings33.png', (20, 195, 1180, 725), 'pid33_crop.png'),
    ('settings45.png', (20, 195, 1180, 725), 'pid45_crop.png'),
]:
    with Image.open(ASSETS / name) as im:
        im.crop(box).save(ASSETS / target)

doc = Document()
section = doc.sections[0]
section.page_width = Mm(210)
section.page_height = Mm(297)
section.top_margin = Mm(17)
section.bottom_margin = Mm(17)
section.left_margin = Mm(20)
section.right_margin = Mm(20)
section.footer_distance = Mm(8)

for name in ['Normal', 'Title', 'Subtitle', 'Heading 1', 'Heading 2', 'Caption']:
    style = doc.styles[name]
    style.font.name = '맑은 고딕'
    style.element.get_or_add_rPr().rFonts.set(qn('w:eastAsia'), '맑은 고딕')
    style.font.color.rgb = RGBColor(0, 0, 0)
    for border in list(style.element.xpath('./w:pPr/w:pBdr')):
        border.getparent().remove(border)
    style.paragraph_format.space_after = Pt(7)
    style.paragraph_format.line_spacing = 1.12
doc.styles['Normal'].font.size = Pt(10.5)
doc.styles['Title'].font.size = Pt(24)
doc.styles['Title'].font.bold = True
doc.styles['Heading 1'].font.size = Pt(16)
doc.styles['Heading 1'].paragraph_format.space_before = Pt(6)
doc.styles['Heading 2'].font.size = Pt(12)
doc.styles['Heading 2'].font.bold = True
doc.styles['Caption'].font.size = Pt(9)
doc.styles['Caption'].font.italic = False

footer = section.footer.paragraphs[0]
footer.alignment = WD_ALIGN_PARAGRAPH.RIGHT
footer.add_run('GMTTurntable 변경 보고서  |  ').font.size = Pt(8)
field = OxmlElement('w:fldSimple'); field.set(qn('w:instr'), 'PAGE')
footer._p.append(field)

def p(text, bold=False):
    para = doc.add_paragraph()
    para.add_run(text).bold = bold
    return para

def h(text):
    return doc.add_heading(text, level=1)

def image(name, caption, width=168):
    para = doc.add_paragraph()
    para.alignment = WD_ALIGN_PARAGRAPH.CENTER
    para.paragraph_format.space_after = Pt(2)
    shape = para.add_run().add_picture(str(ASSETS / name), width=Mm(width))
    shape._inline.docPr.set('descr', caption)
    para.paragraph_format.keep_with_next = True
    cap = doc.add_paragraph(caption, style='Caption')
    cap.alignment = WD_ALIGN_PARAGRAPH.CENTER

def table(headers, rows, widths):
    t = doc.add_table(rows=1, cols=len(headers))
    t.alignment = WD_TABLE_ALIGNMENT.CENTER
    t.autofit = False
    for c, width in zip(t.columns, widths): c.width = Mm(width)
    for i, value in enumerate(headers): t.rows[0].cells[i].text = value
    for row in rows:
        cells = t.add_row().cells
        for i, value in enumerate(row): cells[i].text = str(value)
    borders = OxmlElement('w:tblBorders')
    for edge in ['top','left','bottom','right','insideH','insideV']:
        elem=OxmlElement('w:'+edge)
        for k,v in [('val','single'),('sz','4'),('color','D9D9D9')]: elem.set(qn('w:'+k),v)
        borders.append(elem)
    t._tbl.tblPr.append(borders)
    margins = OxmlElement('w:tblCellMar')
    for edge in ['top','left','bottom','right']:
        e=OxmlElement('w:'+edge);e.set(qn('w:w'),'90');e.set(qn('w:type'),'dxa');margins.append(e)
    t._tbl.tblPr.append(margins)
    for ri, row in enumerate(t.rows):
        no_split = OxmlElement('w:cantSplit'); row._tr.get_or_add_trPr().append(no_split)
        for ci,cell in enumerate(row.cells):
            cell.width=Mm(widths[ci]);cell.vertical_alignment=WD_CELL_VERTICAL_ALIGNMENT.CENTER
            shade=OxmlElement('w:shd');shade.set(qn('w:fill'), 'DCE6F1' if ri==0 else ('F5F7FA' if ri%2==0 else 'FFFFFF'))
            cell._tc.get_or_add_tcPr().append(shade)
            for para in cell.paragraphs:
                para.paragraph_format.space_after=Pt(2)
                para.paragraph_format.line_spacing=1.05
                for run in para.runs:
                    run.font.size=Pt(9.5);run.bold=ri==0
        if ri==0:
            repeat=OxmlElement('w:tblHeader');row._tr.get_or_add_trPr().append(repeat)
    doc.add_paragraph().paragraph_format.space_after=Pt(0)
    return t

doc.add_paragraph('GMTTurntable 앱 변경 보고서', style='Title')
p('속도별 제어 설정과 화면 밝기 관리', True)
p('작성일 2026년 11월 19일  |  화면 캡처 앱 1.0.7  |  버전 코드 8')
p('33.3 RPM과 45 RPM의 속도 PID 및 전류 PI를 각각 저장하고, 속도를 바꿀 때 정지 확인 후 해당 게인을 적용하도록 변경했습니다. 앱 사용 중 화면 꺼짐을 방지하고, 5분간 입력이 없으면 화면 밝기를 30%로 낮추며 입력 또는 백그라운드 전환 시 복원합니다.')
table(['변경 항목','반영 내용'], [
    ['속도별 설정','33.3 RPM과 45 RPM의 PID 및 PI를 분리 저장'],
    ['운전 명령','선택한 속도의 게인을 적용한 뒤 운전'],
    ['속도 전환','감속과 정지 확인 후 새 게인 적용 및 재시작'],
    ['화면 관리','화면 켜짐 유지 및 5분 무입력 시 30% 밝기 적용'],
], [36,134])
image('home_crop.png','그림 1 실제 기기의 기본화면 상단 영역',150)
image('rpm_buttons.png','그림 2 기본화면 하단의 속도 선택과 정지 버튼',168)
p('캡처 시점에는 제어 장치가 연결되지 않아 RPM과 정지 버튼이 비활성화되어 있습니다. 캡처는 실제 앱 화면에서 필요한 영역만 잘라 사용했습니다.').runs[0].font.size=Pt(9)

doc.add_page_break()
h('속도별 PID 및 PI 설정 화면')
p('설정화면에서 33.3 RPM 또는 45 RPM을 선택하면 해당 속도의 저장값을 확인하고 수정할 수 있습니다. Velocity PID와 Current PI의 저장 버튼은 각각 해당 항목을 저장합니다.')
image('pid33_crop.png','그림 3 33.3 RPM을 선택한 실제 PID 및 PI 설정 화면')
image('pid45_crop.png','그림 4 45 RPM을 선택한 실제 PID 및 PI 설정 화면')
p('사용 순서', True)
for step in [
    '1. 설정화면에서 33.3 RPM 또는 45 RPM을 선택합니다.',
    '2. 속도 PID와 전류 PI를 입력하고 각각 저장합니다.',
    '3. 제어 장치에 연결합니다.',
    '4. 하단 RPM 버튼을 눌러 게인을 적용하고 운전합니다.',
]:
    p(step).paragraph_format.space_after = Pt(3)
p('화면에 표시된 두 속도의 값은 캡처 시점에 동일합니다. 초기 설정 복사 후 각 속도의 값을 별도로 수정할 수 있으며, 화면의 수치는 권장 튜닝값을 의미하지 않습니다.').runs[0].font.size=Pt(9)

doc.add_page_break()
h('설정 이관과 속도 변경 동작')
doc.add_heading('기존 설정 유지와 초기 설정 생성',level=2)
p('기존에 공통으로 저장하던 velP, velI, velD, curP, curI를 33.3 RPM 설정의 초기값으로 사용합니다. 45 RPM의 저장 항목이 없으면 33.3 RPM의 대응 값을 복사하고, 이미 저장된 45 RPM 값은 유지합니다. 설정값이 비어 있으면 장치 연결 후 읽은 값으로 누락 항목을 채웁니다.')
table(['구분','33.3 RPM','45 RPM'],[
    ['저장 키 접두사','rpm33_','rpm45_'],
    ['속도 제어 항목','velP  velI  velD','velP  velI  velD'],
    ['전류 제어 항목','curP  curI','curP  curI'],
    ['운전 시 사용값','33.3 RPM용 저장값','45 RPM용 저장값'],
], [37,66.5,66.5])
doc.add_heading('RPM 버튼을 누른 뒤 실행 순서',level=2)
p('정지 지령 및 감속  →  실제 정지 확인  →  선택 속도의 Velocity PID 전송  →  Current PI 전송  →  목표 RPM으로 가속', True)
p('현재 구현은 시작 시에도 먼저 0 RPM 지령과 새 정지 측정값을 확인합니다. 가속과 감속에는 구동 설정에 저장된 시간을 사용합니다. 캡처된 구동 설정은 기어비 10.000, 가속 0.5초, 감속 0.5초입니다.')
table(['조건','처리'],[
    ['정지 확인','0 RPM 지령 전송 이후 수신된 1초 이내 측정값이 ±0.1 RPM 이내'],
    ['정지 확인 제한','설정한 감속 시간에 15초를 더한 시간 내 확인'],
    ['게인 누락 또는 비정상 값','오류를 표시하고 운전을 시작하지 않음'],
    ['전환 중 정지 버튼 입력','진행 중인 재시작을 취소하고 정지 지령 유지'],
    ['연결 해제 또는 게인 전송 실패','재시작을 취소하고 오류 처리'],
    ['전환 중 추가 속도 명령','중복 실행을 막도록 RPM 버튼 비활성화'],
], [44,126])
p('설정화면의 저장은 앱에 값을 보관하는 작업입니다. 모터에 대한 게인 전송은 RPM 버튼을 눌렀을 때 정지 확인 이후에 실행됩니다.')

doc.add_page_break()
h('화면 켜짐 유지와 자동 밝기 관리')
p('앱이 전면에서 활성화된 동안 화면 켜짐을 유지합니다. 터치와 스크롤, 키 입력 등 사용자 입력이 없으면 5분 타이머가 만료되어 현재 밝기를 확인합니다. BLE 수신 데이터와 그래프 갱신은 사용자 입력으로 취급하지 않습니다.')
table(['상황','화면 밝기 및 타이머 동작'],[
    ['앱 전면 활성화','화면 켜짐 유지 및 5분 타이머 시작'],
    ['5분 무입력이고 밝기 30% 이상','기존 밝기 정보를 보관하고 앱 창 밝기를 30%로 변경'],
    ['5분 무입력이고 밝기 30% 미만','현재 밝기를 유지'],
    ['30% 상태에서 사용자 입력','원래 밝기 또는 시스템 밝기 정책 복원 및 타이머 재시작'],
    ['백그라운드 전환 또는 창 포커스 상실','원래 밝기 복원 및 타이머 취소와 화면 켜짐 유지 해제'],
    ['앱으로 복귀','화면 켜짐 유지 및 새로운 5분 타이머 시작'],
], [54,116])
doc.add_heading('기기에서 확인한 밝기 상태',level=2)
p('2026년 11월 18일 연결 기기의 시스템 진단에서 원래 밝기 약 86%와 앱 창 밝기 30% 적용을 확인했습니다. 11월 19일 화면 캡처 시점에는 밝기가 약 86%인 상태를 확인했습니다.')
table(['확인 항목','진단 값','의미'],[
    ['원래 밝기','0.859698','약 86%'],
    ['유휴 상태 화면 밝기','0.3','30% 적용'],
    ['밝기 적용 사유','override','앱 창의 밝기 지정 적용'],
    ['화면 유지 플래그','KEEP_SCREEN_ON','앱 활성 중 화면 꺼짐 방지'],
], [52,42,76])
p('앱 창 밝기를 변경하므로 휴대폰의 밝기 슬라이더 값은 그대로 남을 수 있습니다. 원래 앱 창 밝기가 시스템 기본값인 경우, 복원 시 시스템 또는 자동 밝기 정책으로 돌아갑니다.')
p('화면 캡처는 표시 내용을 저장하므로 패널의 실제 백라이트 변화를 표현하지 않습니다. 밝기 전후 차이는 기기의 화면 밝기 값과 실제 화면에서 확인해야 합니다.').runs[0].font.size=Pt(9.5)

doc.add_page_break()
h('검증 결과와 배포 확인 사항')
doc.add_heading('기능별 검증 범위',level=2)
table(['검증 항목','결과','검증 범위'],[
    ['설정과 RPM 순서 테스트','12개 통과','설정 이관과 보존, 정지 후 게인 적용, 재시작 취소와 실패 처리'],
    ['화면 관리 테스트','9개 통과','5분 경계, 입력 시 복원, 백그라운드 복원, 30% 미만 유지'],
    ['Android 빌드 검증','성공','Kotlin 컴파일 및 testDebugUnitTest 실행'],
    ['실기기 화면 확인','확인','앱 1.0.7 버전 코드 8의 기본 및 속도별 설정화면 캡처'],
    ['실기기 밝기 확인','확인','화면 밝기 0.3 적용과 화면 켜짐 유지 진단'],
], [43,25,102])
p('현재 캡처는 제어 장치 미연결 상태입니다. 실제 모터를 연결한 33.3 RPM과 45 RPM 간 전환 및 회전 정지 동작은 별도 현장 확인 항목입니다.')
doc.add_heading('16KB 페이지 크기 호환성',level=2)
p('확인한 빌드 환경은 AGP 8.11.1과 NDK 28.2.13676358입니다. NDK r28 이상은 기본적으로 16KB 정렬로 컴파일하므로 r27 이하용 링커 옵션을 추가하지 않았습니다.')
p('11월 18일 검사한 릴리스 AAB의 네이티브 라이브러리 9개가 ELF 정렬 검사에 통과했고, 번들의 PAGE_ALIGNMENT_16K 설정과 디버그 APK의 16KB ZIP 정렬을 확인했습니다. 연결 기기는 4KB 페이지 환경이므로 16KB 기기에서의 실행 검증은 남아 있습니다.')
doc.add_heading('Play Console 출시 버전 구성',level=2)
p('상위 버전 코드의 번들이 하위 버전을 완전히 대체하는 경우 이번 출시 목록에서 버전 코드 7을 제외하고 새 번들을 포함해야 합니다. 새 번들이 출시 목록에 실제로 추가되었는지 확인하고 저장과 검토를 진행합니다. 이미 사용한 버전 코드로 새 번들을 다시 업로드할 때는 코드를 증가시켜야 합니다.')
doc.add_heading('구현 근거와 참고 문서',level=2)
p('구현 파일  lib/main.dart  ·  lib/rpm_settings.dart  ·  lib/rpm_sequence.dart  ·  Android MainActivity.kt  ·  IdleScreenController.kt').runs[0].font.size=Pt(8.5)
p('Android 16KB 페이지 크기 지원\nhttps://developer.android.com/guide/practices/page-sizes?hl=ko\nGoogle Play 버전 준비 및 출시\nhttps://support.google.com/googleplay/android-developer/answer/9859348?hl=ko').runs[0].font.size=Pt(8.5)

doc.core_properties.title = 'GMTTurntable 앱 변경 보고서'
doc.core_properties.subject = '속도별 PID 및 PI 설정과 화면 밝기 관리 변경 및 검증'
doc.core_properties.author = 'GMTTurntable 개발'
doc.core_properties.keywords = 'RPM PID PI 밝기 화면 유지 16KB'
doc.save(OUTPUT)
print(OUTPUT)

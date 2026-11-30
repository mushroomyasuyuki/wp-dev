#!/usr/bin/env python3
"""クローズドテストのテスター管理表(Excel)を作る。"""
from openpyxl import Workbook
from openpyxl.styles import Font, PatternFill, Alignment, Border, Side
from openpyxl.worksheet.datavalidation import DataValidation
from openpyxl.formatting.rule import CellIsRule, FormulaRule
from openpyxl.utils import get_column_letter

wb = Workbook()
thin = Side(style="thin", color="B0B7C3"); border = Border(left=thin,right=thin,top=thin,bottom=thin)
head_fill = PatternFill("solid", fgColor="1565C0"); head_font = Font(bold=True, color="FFFFFF", name="Meiryo")
base = Font(name="Meiryo", size=11)

# ---- 管理表 ----
ws = wb.active; ws.title = "テスター管理表"
cols = [("No",5),("お名前（呼び名）",18),("Gmailアドレス",34),("連絡手段",14),("声かけ日",12),
        ("返事",12),("Androidか",11),("リスト登録",12),("参加リンク送付日",16),("参加日",12),
        ("14日目（自動）",14),("状態",14),("メモ",30)]
for i,(t,w) in enumerate(cols,1):
    c = ws.cell(row=1,column=i,value=t); c.fill=head_fill; c.font=head_font; c.border=border
    c.alignment=Alignment(horizontal="center",vertical="center",wrap_text=True); ws.column_dimensions[get_column_letter(i)].width=w
ws.row_dimensions[1].height=32
N = 25
for r in range(2, N+2):
    ws.cell(row=r,column=1,value=r-1)
    # 14日目 = 参加日 + 13日（参加日を1日目と数える）
    ws.cell(row=r,column=11,value=f'=IF(J{r}="","",J{r}+13)')
    ws.cell(row=r,column=12,value=f'=IF(C{r}="","",IF(J{r}="",IF(F{r}="OK","参加待ち","未確定"),IF(TODAY()>=K{r},"14日達成","参加中")))')
    for c in range(1,14):
        cell=ws.cell(row=r,column=c); cell.border=border; cell.font=base
        cell.alignment=Alignment(vertical="center",wrap_text=(c in (3,13)))
    for c in (5,9,10,11): ws.cell(row=r,column=c).number_format="yyyy/mm/dd"
def dv(formula, col):
    v=DataValidation(type="list",formula1=formula,allow_blank=True); ws.add_data_validation(v); v.add(f"{col}2:{col}{N+1}")
dv('"LINE,メール,電話,会って"',"D"); dv('"OK,保留,断られた,未返信"',"F"); dv('"はい,いいえ,不明"',"G"); dv('"済,未"',"H")
ws.freeze_panes="D2"
green=PatternFill("solid",fgColor="D5F0DC"); yellow=PatternFill("solid",fgColor="FFF2CC"); gray=PatternFill("solid",fgColor="E5E7EB")
ws.conditional_formatting.add(f"L2:L{N+1}",CellIsRule(operator="equal",formula=['"14日達成"'],fill=green))
ws.conditional_formatting.add(f"L2:L{N+1}",CellIsRule(operator="equal",formula=['"参加中"'],fill=PatternFill("solid",fgColor="DCE9FB")))
ws.conditional_formatting.add(f"L2:L{N+1}",CellIsRule(operator="equal",formula=['"参加待ち"'],fill=yellow))
ws.conditional_formatting.add(f"F2:F{N+1}",CellIsRule(operator="equal",formula=['"断られた"'],fill=gray))

# ---- 集計 ----
s = wb.create_sheet("集計")
s.column_dimensions["A"].width=34; s.column_dimensions["B"].width=16; s.column_dimensions["C"].width=44
rng=lambda col: f"'テスター管理表'!{col}2:{col}{N+1}"
rows=[("項目","人数","見方"),
 ("Gmailが集まった人",f'=COUNTA({rng("C")})',"目標：15〜20人（途中で抜ける人がいても12人を切らないように）"),
 ("返事がOKの人",f'=COUNTIF({rng("F")},"OK")',""),
 ("Androidを持っている人",f'=COUNTIF({rng("G")},"はい")',"iPhoneの方はテスターになれません"),
 ("リストに登録済み",f'=COUNTIF({rng("H")},"済")',"Play Consoleのテスターに入れたら「済」"),
 ("参加した人（参加日あり）",f'=COUNT({rng("J")})',"リンクから「テスターになる」を押した日を入れる"),
 ("14日を達成した人",f'=COUNTIF({rng("L")},"14日達成")',""),
 ("現在参加中の人",f'=COUNTIF({rng("L")},"参加中")+COUNTIF({rng("L")},"14日達成")',"12人以上が必要"),
 ("あと何人必要か（12人まで）",'=MAX(0,12-B8)',"0になれば人数の条件は満たしています")]
for i,row in enumerate(rows,1):
    for j,v in enumerate(row,1):
        c=s.cell(row=i,column=j,value=v); c.border=border; c.font=base if i>1 else head_font
        if i==1: c.fill=head_fill; c.alignment=Alignment(horizontal="center")
        if j==3: c.alignment=Alignment(wrap_text=True,vertical="center")
s["B9"].font=Font(name="Meiryo",bold=True,size=14,color="C62828")

# ---- 使い方 ----
h = wb.create_sheet("使い方")
h.column_dimensions["A"].width=100
lines=["【クローズドテストの条件（Google Playの個人アカウント）】",
 "・12人以上のテスターが、14日間連続で参加し続けることが、製品版の公開申請の条件です。",
 "・途中で抜けた人は数えられません。抜けて戻った人は、また14日連続が必要です。",
 "",
 "【進め方】",
 "1. 声をかけた人を「お名前」「連絡手段」「声かけ日」に入れる。返事が来たら「返事」を選ぶ。",
 "2. 相手からGmailアドレスを教えてもらい、「Gmailアドレス」に入れる。Androidのスマホかも聞く。",
 "3. Play Consoleのクローズドテスト →「テスター数」→ メーリングリストに、そのGmailを登録する。登録したら「リスト登録」を「済」に。",
 "4. 審査が通ったら、参加用リンクを送り、「参加リンク送付日」を入れる。",
 "5. 相手が「テスターになる」を押してインストールしたら、その日を「参加日」に入れる。14日目が自動で出ます。",
 "6. 12人以上が14日続いたら、Play Consoleから製品版を申請する。",
 "",
 "【注意】",
 "・Gmailアドレスは、この表と、Play Consoleのテスターリストにだけ使い、他の目的には使わないでください。",
 "・この表は、人のメールアドレスが入るので、人に見せたり、共有したりしないでください。",
 "・テスターには、14日間アプリを消さないでもらい、時々開いて使ってもらいます（利用が少ないと審査で差し戻されることがあります）。"]
for i,t in enumerate(lines,1):
    c=h.cell(row=i,column=1,value=t); c.font=Font(name="Meiryo",bold=t.startswith("【"),size=11); c.alignment=Alignment(wrap_text=True)
wb.move_sheet("使い方",offset=-2)
wb.save("docs/テスター管理表.xlsx"); print("ok")

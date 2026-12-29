"""Populate the styled Excel template in memory using only the production Python runtime."""
import io
import json
import math
import re
import sys
from collections import Counter
from copy import deepcopy
from pathlib import Path
from xml.etree import ElementTree as ET
from zipfile import ZipFile, ZIP_DEFLATED

NS = 'http://schemas.openxmlformats.org/spreadsheetml/2006/main'
ET.register_namespace('x', NS)
TAG = '{' + NS + '}'
CH = '{http://schemas.openxmlformats.org/drawingml/2006/chart}'
ET.register_namespace('c', CH[1:-1])
ET.register_namespace('r', 'http://schemas.openxmlformats.org/officeDocument/2006/relationships')


def xml(root):
    return ET.tostring(root, encoding='utf-8', xml_declaration=True)


def write(cell, value, formula=None):
    cell[:] = []
    if formula:
        ET.SubElement(cell, TAG + 'f').text = formula
    if isinstance(value, str):
        cell.set('t', 'inlineStr')
        ET.SubElement(ET.SubElement(cell, TAG + 'is'), TAG + 't').text = re.sub(r'[\x00-\x1f]', ' ', value)
    else:
        cell.set('t', 'n')
        if value is not None:
            ET.SubElement(cell, TAG + 'v').text = str(value)


def details(raw, rows, header, widths):
    root = ET.fromstring(raw)
    data = root.find(TAG + 'sheetData')
    first, second = list(data)[-2:]
    data.remove(first)
    data.remove(second)
    if len(rows) > 1048576 - header:
        raise ValueError('Excel row limit exceeded')
    write(data[1][0], '  ' + report['period'])
    end = header + max(1, len(rows))
    if header == 9:
        counts = Counter(row[1] for row in rows)
        write(data[2][2], 'Community accounts created. See Member or actor for the new member’s display name.')
        for i in range(3, 8):
            label, total = data[i-1][:2]
            write(total, counts.pop(label[0].text, 0), f'COUNTIF($B$10:$B${end},A{i})')
        if counts:
            raise ValueError('Unknown activity type')
        for pattern in (first, second):
            for item in pattern[8:]:
                item.set('s', pattern[7].get('s'))
    for index, values in enumerate(rows, header+1):
        row = deepcopy(first if index % 2 == 0 else second)
        row.set('r', str(index))
        lines = 1
        for column, cell, value, width in zip('ABCDEFGHIJ'[:len(widths)], row, values, widths, strict=True):
            cell.set('r', column + str(index))
            if isinstance(value, str):
                lines = max(lines, math.ceil(len(value) / (width - 5)))
            write(cell, value)
        row.set('ht', str(min(409, 9 + 18 * lines)))
        data.append(row)
    last = 'ABCDEFGHIJ'[len(widths)-1]
    root.insert(list(root).index(data)+1, ET.Element(TAG + 'autoFilter', ref=f'A{header}:{last}{end}'))
    return xml(root)


def dashboard(raw, cumulative=None):
    scope = cumulative or report
    cache = caches["Cumulative" if cumulative else "Dashboard"]
    root = ET.fromstring(raw)
    cells = {c.get('r'): c for c in root.iter(TAG+'c')}

    for ref in ['A36','A37','D36','D37','G36','G37','G38']:
        cache[ref] = cells[ref].find(TAG+'v').text

    def put(ref, value, formula=None):
        if cumulative and formula and '!' in formula:
            formula = None  # Weekly detail sheets cover only the last seven days.
        write(cells[ref], value, formula)
        cache[ref] = value

    put('A2', '  ' + scope['period'])
    metrics = Counter(cumulative['metrics']) if cumulative else Counter(r[1] for r in rows)
    for i, name in enumerate(['New sign-ups','Equipment donated','Equipment requested','Confirmed pickups','Cancellations'],5):
        put(f'B{i}', metrics[name], f"'Weekly activity'!B{i-2}")
    for i, action in enumerate(['donate','find','request'],5):
        put(f'E{i}', scope['clicks'].get(action+'_equipment_click',0))
    end = max(4,len(searches)+3)
    total_searches = sum(cumulative['searches'].values()) if cumulative else len(searches)
    put('E8', total_searches, f'COUNT(Searches!A4:A{end})')
    put('E9', cumulative['keywords'] if cumulative else sum(r[3]=='Yes' for r in searches), f'COUNTIF(Searches!D4:D{end},"Yes")')
    empty = cumulative['empty'] if cumulative else sum(r[4]==0 for r in searches)
    put('H5', empty, f'COUNTIFS(Searches!E4:E{end},0,Searches!A4:A{end},">0")')
    converted, left, active, visitors = scope['visits']
    for i, value in enumerate([converted,left,active],36):
        put(f'H{i}', value)
    put('H6', converted+left+active, 'SUM(H36:H38)')
    put('H7', visitors)
    put('H8', converted/(converted+left) if converted+left else None, 'IF(SUM(H36:H37)=0,"",H36/SUM(H36:H37))')
    put('H9', empty/total_searches if total_searches else None, 'IF(E8=0,"",H5/E8)')
    last = max(10,len(rows)+9)
    events = f"'Weekly activity'!$B$10:$B${last}"
    if cumulative:
        groups = [Counter(scope[k]) for k in ['searches','requests','donations']]
    else:
        groups = [Counter(r[1] for r in searches)] + [
        Counter(r[3] for r in rows if r[1]==name) for name in ['Equipment requested','Equipment donated']]
    categories = sorted(set(report['categories']).union(*groups)-{'All equipment'})
    for k,(labels,values) in enumerate(['AB','DE','GH']):
        names = categories + (['All equipment'] if k==0 else [])
        overflow = len(names)>8
        names = names[:7]+['Remaining categories'] if overflow else names
        for i in range(12,20):
            name = names[i-12] if i-12<len(names) else ''
            put(labels+str(i),name)
            if not name:
                put(values+str(i),None)
                continue
            count = groups[k][name]
            if overflow and i==19:
                count = sum(groups[k].values())-sum(groups[k][n] for n in names[:7])
                total = ['E8','B7','B6'][k]
                formula = f'{total}-SUM({values}12:{values}18)'
            elif k==0:
                formula = f'COUNTIF(Searches!$B$4:$B${end},A{i})'
            else:
                metric = 5 if k==1 else 4
                formula = f"COUNTIFS({events},'Weekly activity'!$A${metric},'Weekly activity'!$D$10:$D${last},{labels}{i})"
            put(values+str(i),count,formula)
    for i, kind in enumerate(['Gift','Loan'],36):
        put(f'B{i}',scope['offers'].get(kind,0) if cumulative else sum(r[1]=='Equipment donated' and r[8]==kind for r in rows),
            f"""COUNTIFS({events},'Weekly activity'!$A$4,'Weekly activity'!$I$10:$I${last},"{kind}")""")
    completed = scope['completed'] if cumulative else sum(r[1]=='Equipment requested' and r[9]=='Yes' for r in rows)
    put('E36',completed,f"""COUNTIFS({events},'Weekly activity'!$A$5,'Weekly activity'!$J$10:$J${last},"Yes")""")
    put('E37',metrics['Equipment requested']-completed,'B7-E36')
    return xml(root)


def chart(raw):
    root = ET.fromstring(raw)
    sheet = root.find('.//'+CH+'f').text.split('!')[0].strip("'")
    cache = caches[sheet]
    donut = root.find('.//'+CH+'doughnutChart')
    # Use distinct colors for all eight possible categories.
    drawing = '{http://schemas.openxmlformats.org/drawingml/2006/main}'
    series = donut.find(CH+'ser')
    palette = ['126B73','E48D28','3761A0','9B4A80','59AB95','B95637','7858AE','8398AC']
    for i, color in enumerate(palette):
        point = ET.Element(CH+'dPt')
        ET.SubElement(point,CH+'idx',val=str(i))
        fill = ET.SubElement(ET.SubElement(point,CH+'spPr'),drawing+'solidFill')
        ET.SubElement(fill,drawing+'srgbClr',val=color)
        series.insert(3+i,point)
    donut.insert(0,ET.Element(CH+'varyColors',val='1'))
    ET.SubElement(donut,CH+'holeSize',val='58')
    for kind in ['str','num']:
        ref = series.find('.//'+CH+kind+'Ref')
        col, start, stop = re.search(r'!\$([A-Z])\$(\d+):\$[A-Z]\$(\d+)',ref.find(CH+'f').text).groups()
        points = [cache[col+str(i)] for i in range(int(start),int(stop)+1)]
        while points and points[-1] in ('',None):
            points.pop()
        if not points:
            points = ['No activity' if kind == 'str' else 0]
        ref.find(CH+'f').text = f"'{sheet}'!${col}${start}:${col}${int(start)+len(points)-1}"
        target = ref.find(CH+kind+'Cache')
        target.find(CH+'ptCount').set('val',str(len(points)))
        for i,v in enumerate(points):
            ET.SubElement(ET.SubElement(target,CH+'pt',idx=str(i)),CH+'v').text = str(v)
    return xml(root)


report = json.load(sys.stdin)
rows = [r[:5]+r[7:]+r[5:7] for r in report['rows']]
searches = report['searches']
caches = {'Dashboard':{}, 'Cumulative':{}}
out = io.BytesIO()
with ZipFile(Path(__file__).with_name('template.xlsx')) as src, ZipFile(out, 'w', ZIP_DEFLATED) as dest:
    sheets = ['xl/worksheets/sheet%d.xml' % i for i in (1,2,3,4)]
    workbook = ET.fromstring(src.read('xl/workbook.xml'))
    tabs = workbook.find(TAG+'sheets')
    tabs[:] = [tabs[1], tabs[3], tabs[0], tabs[2]]
    parts = {'xl/workbook.xml':xml(workbook),
             sheets[0]:details(src.read(sheets[0]),rows,9,[29,26,34,24,29,23,23,24,21,21]),
             sheets[1]:dashboard(src.read(sheets[1])),
             sheets[3]:dashboard(src.read(sheets[3]),report['cumulative']),
             sheets[2]:details(src.read(sheets[2]),searches,3,[31,29,18,20,16,74])}
    for name in src.namelist():
        raw = parts.get(name) or src.read(name)
        dest.writestr(name, chart(raw) if '/charts/chart' in name else raw)
sys.stdout.buffer.write(out.getvalue())

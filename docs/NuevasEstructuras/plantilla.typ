#let tinta = rgb("#1d2733")
#let gris = rgb("#6b7683")
#let tenue = rgb("#c9d0d8")
#let azul = rgb("#1f5fa8")
#let naranja = rgb("#c85a11")
#let verde = rgb("#23794a")
#let rojo = rgb("#b8322a")
#let mono = "DejaVu Sans Mono"

#let relleno(c) = if c == tinta { white } else { c.lighten(85%) }

#let presentacion(titulo: "", cuerpo) = {
  set document(title: titulo)
  set page(
    width: 25.4cm, height: 14.29cm,
    margin: (x: 1.4cm, top: 0.95cm, bottom: 1.15cm),
    footer: context {
      if counter(page).get().first() > 1 {
        set text(size: 10pt, fill: gris)
        [#titulo #h(1fr) #counter(page).display()]
      }
    },
  )
  set text(font: ("Lato", "Libertinus Serif"), size: 17pt, fill: tinta, lang: "es")
  set par(leading: 0.6em, spacing: 0.85em)
  set list(marker: text(fill: azul)[•], spacing: 0.7em)
  set enum(spacing: 0.7em)
  show raw: set text(font: mono)
  show raw.where(block: true): it => block(
    width: 100%, inset: 10pt, radius: 4pt, fill: rgb("#f3f5f7"), text(size: 10.5pt, it))
  show raw.where(block: false): set text(size: 0.95em)
  set table(stroke: (x, y) => if y == 0 { (bottom: 1pt + tinta) } else { (bottom: 0.5pt + tenue) },
    inset: (x: 8pt, y: 7pt), align: left + horizon)
  show table.cell.where(y: 0): set text(weight: "bold")
  cuerpo
}

#let portada(titulo, bajada, dibujo) = {
  v(0.6cm)
  text(size: 42pt, weight: "bold", titulo)
  v(-0.35cm)
  block(width: 19cm, text(size: 18pt, fill: gris, bajada))
  v(1fr)
  align(center, dibujo)
  v(1fr)
}

// Reduce la escala del cuerpo hasta que quepa; si ni así cabe, falla en vez de crear otra página.
#let lamina(titulo, cuerpo) = {
  pagebreak(weak: true)
  block(below: 0.8cm, text(size: 25pt, weight: "bold", titulo))
  block(height: 1fr, width: 100%, layout(area => {
    let cabe(f) = measure(block(width: area.width / f, cuerpo)).height * f <= area.height
    let f = (1.0, 0.96, 0.92, 0.88, 0.84, 0.8, 0.76).find(cabe)
    assert(f != none, message: "No cabe la lámina: " + repr(titulo))
    scale(f * 100%, origin: top + left, reflow: true, block(width: area.width / f, cuerpo))
  }))
}

#let columnas(..partes, ancho: (1fr, 1fr), alinear: top) = grid(
  columns: ancho, column-gutter: 0.9cm, align: alinear, ..partes)

#let clave(color: azul, cuerpo) = block(
  width: 100%, inset: (x: 12pt, y: 9pt), radius: 4pt, fill: color.lighten(90%), cuerpo)

#let rotulo(cuerpo, color: gris) = text(size: 13pt, weight: "bold", fill: color, cuerpo)

// Lienzo: coordenadas en cm, origen arriba a la izquierda.
#let lienzo(w, h, ..partes) = box(width: w * 1cm, height: h * 1cm, partes.pos().flatten().join())

#let texto(x, y, cuerpo, tam: 12pt, color: tinta, peso: "regular", fuente: auto) = place(
  top + left, dx: (x - 6) * 1cm, dy: (y - 1) * 1cm,
  box(width: 12cm, height: 2cm, align(center + horizon,
    if fuente == auto { text(size: tam, fill: color, weight: peso, cuerpo) }
    else { text(size: tam, fill: color, weight: peso, font: fuente, cuerpo) })))

#let caja(x, y, w, h, cuerpo, color: tinta, fondo: auto, tam: 12pt, grosor: 1.1pt, radio: 2pt) = place(
  top + left, dx: x * 1cm, dy: y * 1cm,
  rect(width: w * 1cm, height: h * 1cm, radius: radio, inset: 0pt,
    stroke: grosor + color,
    fill: if fondo == auto { if color == tinta or color == tenue { white } else { relleno(color) } } else { fondo },
    align(center + horizon, text(size: tam, font: mono, fill: if color == tenue { gris } else { color }, cuerpo))))

#let nodo(x, y, cuerpo, r: 0.42, color: tinta, fondo: auto, letra: auto, tam: 12pt, grosor: 1.3pt) = place(
  top + left, dx: (x - r) * 1cm, dy: (y - r) * 1cm,
  circle(radius: r * 1cm, inset: 0pt, stroke: grosor + color,
    fill: if fondo == auto { if color == tinta or color == tenue { white } else { relleno(color) } } else { fondo },
    align(center + horizon, text(size: tam, font: mono, fill: if letra == auto { color } else { letra }, cuerpo))))

#let linea(x1, y1, x2, y2, color: tinta, grosor: 1.2pt, trazo: "solid") = place(top + left,
  line(start: (x1 * 1cm, y1 * 1cm), end: (x2 * 1cm, y2 * 1cm),
    stroke: (paint: color, thickness: grosor, dash: trazo)))

#let flecha(x1, y1, x2, y2, color: tinta, grosor: 1.2pt, trazo: "solid", punta: 0.2) = {
  let largo = calc.sqrt(calc.pow(x2 - x1, 2) + calc.pow(y2 - y1, 2))
  let (ux, uy) = ((x2 - x1) / largo, (y2 - y1) / largo)
  let (bx, by) = (x2 - ux * punta, y2 - uy * punta)
  let a = punta * 0.42
  linea(x1, y1, bx, by, color: color, grosor: grosor, trazo: trazo)
  place(top + left, polygon(fill: color,
    (x2 * 1cm, y2 * 1cm),
    ((bx - uy * a) * 1cm, (by + ux * a) * 1cm),
    ((bx + uy * a) * 1cm, (by - ux * a) * 1cm)))
}

// Árbol binario: n(clave, izq, der, ..estilo); sub("A") es un subárbol cualquiera.
#let n(clave, ..args) = {
  let hijos = args.pos()
  (clave: clave, izq: hijos.at(0, default: none), der: hijos.at(1, default: none),
    sub: false, estilo: args.named())
}
#let sub(nombre, ..estilo) = (clave: nombre, izq: none, der: none, sub: true, estilo: estilo.named())

#let ubicar(t, prof, x) = {
  if t == none { return (nodos: (), aristas: (), x: x, raiz: none) }
  let i = ubicar(t.izq, prof + 1, x)
  let yo = (i.x, prof)
  let d = ubicar(t.der, prof + 1, i.x + 1)
  let aristas = i.aristas + d.aristas
  for h in (i, d) { if h.raiz != none { aristas.push((yo, h.raiz)) } }
  (nodos: i.nodos + ((pos: yo, t: t),) + d.nodos, aristas: aristas, x: d.x, raiz: yo)
}

#let arbol(t, dx: 1.0, dy: 1.25, r: 0.42, tam: 12pt, notas: (:)) = {
  let g = ubicar(t, 0, 0)
  let margen = r + 0.15
  let px(p) = margen + p * dx
  let py(p) = margen + p * dy
  let prof = calc.max(..g.nodos.map(q => q.pos.at(1)))
  lienzo(2 * margen + (g.x - 1) * dx, 2 * margen + prof * dy + 0.3,
    g.aristas.map(((a, b)) => linea(px(a.at(0)), py(a.at(1)), px(b.at(0)), py(b.at(1)), color: gris)),
    g.nodos.map(q => {
      let (x, y) = (px(q.pos.at(0)), py(q.pos.at(1)))
      if q.t.sub {
        place(top + left, polygon(fill: rgb("#eef1f4"), stroke: 1pt + gris,
          (x * 1cm, (y - r) * 1cm), ((x - r) * 1cm, (y + r) * 1cm), ((x + r) * 1cm, (y + r) * 1cm)))
        texto(x, y + 0.14, q.t.clave, tam: tam - 2pt, color: gris)
      } else { nodo(x, y, q.t.clave, r: r, tam: tam, ..q.t.estilo) }
      let nota = notas.at(q.t.clave, default: none)
      if nota != none { texto(x, y + r + 0.25, nota, tam: 9.5pt, color: gris) }
    }))
}

#let paso = align(center + horizon, box(width: 1.4cm, height: 0.5cm, flecha(0.1, 0.25, 1.3, 0.25, color: gris)))

#import "plantilla.typ": *
#show: presentacion.with(titulo: "Árbol Rojo-Negro")

#let N(k, ..h) = n(k, ..h, color: tinta, fondo: tinta, letra: white)
#let R(k, ..h) = n(k, ..h, color: rojo, fondo: rojo, letra: white)
#let X = n("X", color: azul)
#let final = N("20", N("12", R("10"), R("15")), N("30"))
#let completo = N("20", R("12", N("10"), N("15", none, R("17"))), N("30"))
#let antes-despues(a, b, ..o) = grid(columns: (auto, auto, auto), column-gutter: 0.5cm, align: center + horizon,
  arbol(a, ..o), paso, arbol(b, ..o))

#portada[Árbol Rojo-Negro][Un árbol de búsqueda que se conforma con un equilibrio aproximado y, a cambio, casi no rota.][
  #arbol(completo, dx: 1.5, dy: 1.3, r: 0.5, tam: 14pt)
]

#lamina[El AVL es muy estricto; aquí se afloja la regla][
  #columnas[
    Tu `AVLTree` exige que las alturas de dos hermanos difieran a lo sumo en 1. Buscar es muy rápido, pero al eliminar puede tener que rotar *en cada nivel* hasta la raíz.

    El Rojo-Negro permite que un lado llegue a ser el doble de alto que el otro.
  ][
    #table(columns: (1.3fr, 1fr, 1.1fr),
      [], [AVL], [Rojo-Negro],
      [Altura máxima], [$1.44 log_2 n$], [$2 log_2 (n+1)$],
      [Rotaciones al insertar], [hasta 2], [hasta 2],
      [Rotaciones al eliminar], [$O(log n)$], [hasta 3],
      [Dato por nodo], [balance], [1 bit de color])
  ]
  #v(0.3cm)
  #clave[*Regla práctica.* Muchas búsquedas y pocos cambios: AVL. Inserciones y eliminaciones constantes: Rojo-Negro. Es el árbol habitual detrás de `std::map` y `std::set`.]
]

#lamina[Cuatro reglas bastan para mantener el equilibrio][
  #columnas(ancho: (1.15fr, 1fr))[
    + Cada nodo es rojo o negro.
    + La raíz es negra, y los enlaces nulos cuentan como negros.
    + Un nodo rojo no tiene hijos rojos.
    + Todo camino desde un nodo hasta un nulo cruza la misma cantidad de negros: su *altura negra*.

    #clave[*¿Por qué equilibra?* El camino más corto es todo negro. El más largo alterna negro y rojo. Con igual cantidad de negros, uno mide a lo sumo el doble que el otro.]
  ][
    #align(center)[
      #arbol(completo, dx: 1.5, dy: 1.45, r: 0.48, tam: 13pt)

      #text(size: 14pt)[
        20 → 30 → nulo: 2 negros \
        20 → 12 → 10 → nulo: 2 negros \
        20 → 12 → 15 → 17 → nulo: 2 negros
      ]
    ]
  ]
]

#lamina[Es un árbol B disfrazado: cada rojo se funde con su padre][
  #columnas(alinear: horizon)[
    #align(center, arbol(completo, dx: 1.5, dy: 1.45, r: 0.48, tam: 13pt))
  ][
    #align(center, lienzo(9.6, 4.2,
      linea(3.7, 0.9, 1.0, 3.0, color: gris), linea(4.8, 0.9, 4.8, 3.0, color: gris), linea(5.9, 0.9, 8.6, 3.0, color: gris),
      caja(3.7, 0.1, 1.1, 0.85, "12", color: rojo), caja(4.8, 0.1, 1.1, 0.85, "20"),
      caja(0.45, 3.0, 1.1, 0.85, "10"),
      caja(3.7, 3.0, 1.1, 0.85, "15"), caja(4.8, 3.0, 1.1, 0.85, "17", color: rojo),
      caja(8.05, 3.0, 1.1, 0.85, "30")))
  ]
  #v(0.4cm)
  - Un negro con sus hijos rojos forma una página de 1 a 3 claves: un árbol 2-3-4.
  - *Altura negra constante* equivale a que *todas las hojas de un árbol B estén al mismo nivel*.
  - *Recolorear* equivale a *dividir una página llena* y subir la clave del medio.

  Si entiendes tu `BTree`, ya conoces la razón de cada regla.
]

#lamina[Insertar: el nodo nuevo entra rojo, y se mira al tío][
  Entrar rojo no altera ninguna altura negra. Lo único que puede romperse es «rojo con padre rojo».
  #v(0.2cm)
  #grid(columns: (1fr, 1fr, 1fr), column-gutter: 0.7cm,
    [
      #rotulo(color: rojo)[Tío rojo]
      #align(center, arbol(N("A", R("P", R("Z")), R("T")), notas: (T: "tío", Z: "nuevo"), dx: 1.1))
      *Recolorear*: padre y tío a negro, abuelo a rojo. El conflicto puede subir dos niveles.
    ], [
      #rotulo(color: azul)[Tío negro, en línea]
      #align(center, arbol(N("A", R("P", R("Z")), N("T")), notas: (T: "tío", Z: "nuevo"), dx: 1.1))
      *Una rotación* en el abuelo e intercambio de colores. Termina.
    ], [
      #rotulo(color: naranja)[Tío negro, en zigzag]
      #align(center, arbol(N("A", R("P", none, R("Z")), N("T")), notas: (T: "tío", Z: "nuevo"), dx: 1.1))
      *Rotar el padre* para dejarlo en línea, y aplicar el caso anterior.
    ])
  #v(0.2cm)
  #text(size: 14pt, fill: gris)[Los casos simétricos se resuelven igual, cambiando izquierda por derecha.]
]

#lamina[Insertar 10, 20, 30: conflicto en línea][
  #grid(columns: (1fr, auto, 1.2fr, auto, 1.2fr), align: center + horizon, column-gutter: 0.3cm,
    arbol(N("10", none, R("20"))), paso,
    arbol(N("10", none, R("20", none, R("30"))), notas: ("30": "nuevo")), paso,
    arbol(N("20", R("10"), R("30"))))
  #v(0.4cm)
  #columnas[
    + 10 es la raíz: se pinta de negro.
    + 20 entra rojo bajo un negro: sin conflicto.
    + 30 entra rojo bajo 20, que es rojo. Su tío es nulo, es decir, negro.
  ][
    Los tres están en línea: rotación a la izquierda en 10. El 20 sube y queda negro; el 10 baja y queda rojo.

    #clave[Tras rotar, la cima del subárbol es negra, así que nada más arriba puede quejarse: *aquí se termina*.]
  ]
]

#lamina[Insertar 15 y luego 12: recolorear y zigzag][
  #rotulo[Insertar 15: el tío (30) es rojo, basta recolorear]
  #align(center, grid(columns: 5, align: center + horizon, column-gutter: 0.3cm,
    arbol(N("20", R("10", none, R("15")), R("30")), dy: 1.05), paso,
    arbol(N("20", N("10", none, R("15")), N("30")), dy: 1.05), [],
    box(width: 7cm, align(left, text(size: 14pt)[El abuelo 20 pasaría a rojo, pero es la raíz y vuelve a negro. Así crece la altura negra del árbol.]))))
  #rotulo[Insertar 12: padre 15 rojo, tío nulo, zigzag → dos rotaciones]
  #align(center, grid(columns: 5, align: center + horizon, column-gutter: 0.3cm,
    arbol(N("20", N("10", none, R("15", R("12"))), N("30")), dy: 1.05, notas: ("12": "nuevo")), paso,
    arbol(N("20", N("10", none, R("12", none, R("15"))), N("30")), dy: 1.05), paso,
    arbol(final, dy: 1.05)))
]

#lamina[Insertar 17: el conflicto se resuelve solo con colores][
  #align(center, antes-despues(N("20", N("12", R("10"), R("15", none, R("17"))), N("30")), completo, dx: 1.3, r: 0.46))
  #v(0.2cm)
  #columnas(ancho: (1fr, 1.25fr))[
    - Padre 15 rojo, tío 10 rojo: ambos pasan a negro.
    - El abuelo 12 pasa a rojo. Su padre, 20, es negro: fin.
    - Ninguna rotación.
  ][
    ```cpp
    if (is_red(uncle)) {
        parent->m_red = uncle->m_red = false;
        grand->m_red = true;
        node = grand;
        continue;
    }
    ```
  ]
]

#lamina[Eliminar: el problema aparece al quitar un negro][
  Como en tu `BinaryTree`, si el nodo tiene dos hijos se reemplaza por su sucesor. Al final se desengancha un nodo con *un hijo como máximo*:
  #v(0.2cm)
  #table(columns: (1.1fr, 1.6fr, 1.2fr),
    [Nodo desenganchado], [Consecuencia], [Arreglo],
    [Rojo], [Ninguna altura negra cambia], [Nada],
    [Negro con hijo rojo], [Falta un negro en ese camino], [Pintar al hijo de negro],
    [Negro sin hijos], [Falta un negro y no hay a quién pintar], [Doble negro])
  #v(0.3cm)
  #clave(color: naranja)[*Doble negro (X).* Es una marca temporal: «a este camino le falta un negro». Hay que conseguirlo del hermano, o pasar la deuda al padre.]
]

#lamina[Doble negro: el hermano H decide entre cuatro casos][
  #let P(..h) = n("P", ..h, color: tinta)
  #let fila(t, a, b, nota) = block(width: 100%)[
    #rotulo(color: azul, t)
    #v(-0.25cm)
    #align(center, scale(92%, reflow: true, antes-despues(a, b, dx: 0.88, dy: 1.0, r: 0.38, tam: 11pt)))
    #v(-0.3cm)
    #text(size: 13pt, nota)
  ]
  #v(-0.2cm)
  #grid(columns: (1fr, 1fr), column-gutter: 0.9cm, row-gutter: 0.4cm,
    fila([1. H rojo], N("P", X, R("H", N("a"), N("b"))), N("H", R("P", X, N("a")), N("b")))[Rotar P. El nuevo hermano (a) es negro: continuar con 2, 3 o 4.],
    fila([2. H negro, sobrinos negros], P(X, N("H", N("a"), N("b"))), n("P", N("x"), R("H", N("a"), N("b")), color: azul))[H a rojo y la deuda sube a P. Si P era rojo, se pinta de negro y termina.],
    fila([3. Sobrino cercano rojo, lejano negro], P(X, N("H", R("a"), N("b"))), P(X, N("a", none, R("H", none, N("b")))))[Rotar H para que el rojo quede lejos: pasa al caso 4.],
    fila([4. Sobrino lejano rojo], P(X, N("H", sub("a"), R("b"))), n("H", N("P", N("x"), sub("a")), N("b"), color: tinta))[Rotar P. H toma el color de P; P y b quedan negros. Termina.])
  #text(size: 12pt, fill: gris)[Nodo blanco: cualquier color. Azul: lleva la deuda; en x ya está saldada.]
]

#lamina[Eliminar 30 recorre los casos 1, 3 y 4][
  #let o = (dx: 1.1, dy: 1.05, r: 0.41)
  #grid(columns: (auto, auto, auto), column-gutter: 0.5cm, row-gutter: 0.3cm, align: center + horizon,
    arbol(N("20", R("12", N("10"), N("15", none, R("17"))), X), ..o), paso,
    arbol(N("12", N("10"), R("20", N("15", none, R("17")), X)), ..o),
    text(size: 13pt)[30 era negro sin hijos: queda X.], [], text(size: 13pt)[*Caso 1*: hermano 12 rojo, rotar 20 a la derecha.],
    arbol(N("12", N("10"), R("20", N("17", R("15")), X)), ..o), paso,
    arbol(N("12", N("10"), R("17", N("15"), N("20"))), ..o),
    text(size: 13pt)[*Caso 3*: sobrino cercano 17 rojo, rotar 15.], [], text(size: 13pt)[*Caso 4*: rotar 20; 17 hereda el rojo.])
  #v(0.1cm)
  #clave[Tres rotaciones: el máximo posible. En la práctica la mayoría de las eliminaciones necesita una o ninguna.]
]

#lamina[En tu repositorio: hereda de `BinaryTree`, como el AVL][
  #columnas(ancho: (1.35fr, 1fr))[
    ```cpp
    void after_insert(NodePtr node) override {
        while (is_red(node->m_pParent)) {
            NodePtr parent = node->m_pParent;
            NodePtr grand = parent->m_pParent;
            Bool side = side_of(parent);
            NodePtr uncle = grand->m_pChild[!side];
            if (is_red(uncle)) {
                parent->m_red = uncle->m_red = false;
                grand->m_red = true;
                node = grand;
                continue;
            }
            if (side_of(node) != side)
                parent = rotate(parent, side);
            parent->m_red = false;
            grand->m_red = true;
            rotate(grand, !side);
            break;
        }
        this->m_root->m_red = false;
    }
    ```
  ][
    #set text(size: 15pt)
    Ya tienes `rotate`, `side_of` y los ganchos `after_insert` y `take_place`. El segundo se redefine para copiar el color al reemplazo.

    #clave(color: naranja)[*Falta una pieza.* `after_remove(padre, lado)` no dice de qué color era el nodo quitado, y a esa altura ya fue liberado. Si no tenía hijos, no hay cómo deducirlo.]

    Solución breve: un gancho virtual al inicio de `detach`, que guarde el color antes de desenganchar. El AVL no lo redefine y no cambia.
  ]
]

#lamina[Comprueba que lo entendiste][
  + ¿Puede existir un árbol Rojo-Negro válido con todos sus nodos negros?
  + ¿Por qué no se inserta el nodo nuevo como negro?
  + Un nodo negro tiene un único hijo. ¿De qué color es ese hijo?
  + ¿Todo AVL se puede colorear como Rojo-Negro?

  #v(0.3cm)
  #line(length: 100%, stroke: 0.5pt + tenue)
  #text(size: 14.5pt)[
    *Respuestas*
    + Sí, si es perfecto: todos los niveles completos.
    + Alargaría en un negro un solo camino, y rompería la regla 4 siempre, salvo en la raíz. Rojo solo rompe la 3, y no siempre.
    + Rojo. Si fuera negro, ese lado tendría más negros que el lado nulo.
    + Sí. Al revés no: un Rojo-Negro puede tener hermanos cuyas alturas difieren en más de 1.
  ]
]

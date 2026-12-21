# Guía de exposición y posibles preguntas del profesor (`Sheet` / `ExprTree`)

Guía rápida con **qué explicar** y **qué código exacto mostrar** ante las preguntas más probables sobre la implementación de la hoja de cálculo.

---

## 1. ¿Cómo maneja los paréntesis?

### Qué decir
1. **No generan nodos en el AST**: los paréntesis no existen como nodos en el árbol; solo cambian la **precedencia** al decidir qué subárbol queda debajo de qué operador.
2. En el parser de descenso recursivo, cuando `primary()` encuentra `(`, vuelve a llamar al nivel más bajo de la gramática (`compare()`), construye ese subárbol completo y exige el `)` de cierre con `expect(Tok::RParen)`.
3. Si falta el `)` de cierre, `expect` lanza `ExprError("#SYNTAX")` y los `unique_ptr` (`Owned`) liberan automáticamente los nodos ya construidos sin fugas de memoria.
4. Para evitar desbordar la pila con paréntesis muy profundos, `primary()` usa `DepthGuard` (1 nivel por paréntesis, límite `expr_max_depth = 512`).

### Qué código mostrar
* **`containers/spreadsheet/exprtree.h` — `Parser::primary()` (líneas 262-273):**
```cpp
Owned primary() {
    DepthGuard guard(m_depth);
    Token token = take();
    switch (token.type) {
    ...
    case Tok::LParen: {
        Owned inner = compare();   // reinicia la precedencia desde el nivel más bajo
        expect(Tok::RParen);       // si falta ')', lanza #SYNTAX y Owned libera todo
        return inner;
    }
```
* **Ejemplo visual (salida de `./main sheet-steps`):**
```text
(A1+A2)*2                         A1+A2*2
   *                                +
  ┌┴┐                              ┌┴┐
  + 2                             A1 *
 ┌┴─┐                               ┌┴┐
A1 A2                              A2 2
```

---

## 2. ¿Cómo maneja las funciones básicas (`SUMA`, `PROM`, `MAX`, `MIN`, `CONTAR`, `SI`, `CONCAT`, `LARGO`)?

### Qué decir
1. **Cómo caben $N$ argumentos en un árbol binario:** un nodo `Call` (`SUMA`, `PROM`, etc.) tiene un solo hijo izquierdo (`m_pChild[0]`), y los argumentos se encadenan hacia la derecha usando nodos `Kind::List` (`,`). Un rango como `A1:B3` se guarda como una sola hoja `Kind::Range`.
2. **Despacho por tabla (`HashTable`):** las funciones normales están registradas en `ExprOps::functions()` (`containers/spreadsheet/exprvalue.h`). `SUMA`, `PROM`, `MAX`, `MIN` y `CONTAR` ignoran textos (`is_number()`) tanto en argumentos directos como en rangos (`MAX`/`MIN` devuelven `0` sin números; `PROM` lanza `#DIV/0`). `CONCAT` y `LARGO` trabajan con texto/números en rangos o escalares.
3. **Cortocircuito en `SI(cond, a, b)`:** `SI` no se evalúa en `functions()`, sino directamente en `ExprTree::evaluate()` (`kind_handlers[Kind::Call]` / `task_handlers[Task::Op::SiBranch]`): primero evalúa solo la condición y después encola **únicamente** la rama elegida (`=SI(1=1, 1, 1/0)` da `1` sin disparar `#DIV/0`).
4. **Expansión adaptativa de rangos (`Sheet::expand`):** si el rectángulo `cols * rows` es mayor que las celdas guardadas (`cols > m_cells.size() / rows`), recorre `m_cells` y ordena los resultados por `(col, row)` en vez de buscar celda por celda; así el orden es siempre determinista y no depende del tamaño de la hoja.

### Qué código mostrar
* **`containers/spreadsheet/exprtree.h` — `Parser::arguments()` (líneas 294-299):** encadenado de $N$ argumentos con `,`.
* **`containers/spreadsheet/exprvalue.h` — `ExprOps::functions()` (líneas 180-210):** registro en `HashTable` de `SUMA`, `CONTAR`, `PROM`, `MAX`, `MIN`, `CONCAT`, `LARGO`.
* **`containers/spreadsheet/exprtree.h` — `kind_handlers[Kind::Call]` y `task_handlers[Task::Op::SiBranch]` en `evaluate()` (líneas 469-515):** cómo `SI` evalúa solo la condición y luego la rama ganadora.
* **`containers/spreadsheet/spreadsheet.h` — `Sheet::expand()` (líneas 128-174):** expansión adaptativa por `(col, row)`.

---

## 3. ¿Cómo funciona la persistencia (`<<` y `>>`)?

### Qué decir
1. **Se guarda el texto fuente, no el AST:** `m_cells` es una `HashTable<string, string>` (respaldada por un `AVLTree`), así que `Sheet` reutiliza los mixins `PrintableOp` y `ReadableOp` del proyecto mediante `write_stream()` y `read_stream()`.
2. **Formato y comillas:** se serializa como `[(A1,10),(B1,"=(A1+A2)*2"),...]`. Como una fórmula tiene paréntesis y comas (por ejemplo `=SUMA(A1,A3)`), `GeneralNode` (`write_field`/`read_field`) la envuelve entre comillas escapando `\"` y `\\`.
3. **Validación segura al leer (`read_stream`):**
   * Lee primero a un mapa temporal `loaded` y construye `cells`.
   * Rechaza saltos de línea (`\n`, `\r` en `validate_source`), nombres inválidos (`normalize`) y **duplicados canónicos** (p. ej. `[(A1,1),(A01,2)]`).
   * Si algo falla, activa `failbit` y la hoja original **no se modifica**. Si todo es válido, reemplaza `m_cells` de golpe con `std::move(cells)` bajo `m_mutex`.
   * Las fórmulas se validan de forma perezosa al evaluar (igual que `set()`), permitiendo guardar y releer una hoja incluso si tiene una celda con `#SYNTAX`.

### Qué código mostrar
* **`containers/spreadsheet/spreadsheet.h` — `write_stream()` y `read_stream()` (líneas 379-405):**
```cpp
std::ostream& write_stream(std::ostream& os) const {
    std::lock_guard lock(this->m_mutex);
    return os << m_cells;
}

std::istream& read_stream(std::istream& is) {
    Cells loaded, cells;
    if (!(is >> loaded)) return is;
    try {
        for (const auto& [name, source] : loaded) {
            validate_source(source);
            std::string key = normalize(name);
            if (cells.contains(key)) {
                is.setstate(std::ios::failbit);
                return is;
            }
            cells[key] = source;
        }
    } catch (const std::invalid_argument&) {
        is.setstate(std::ios::failbit);
        return is;
    }
    std::lock_guard lock(this->m_mutex);
    m_cells = std::move(cells);
    return is;
}
```

---

## 4. ¿Cómo maneja la concurrencia?

### Qué decir
1. **Regla de bloqueo único (`LockableOp::m_mutex`):** `std::mutex` no es recursivo. Por eso **solo los métodos públicos** (`set`, `remove`, `value`, `text`, `formula`, `table_view`, `write_stream`, `read_stream`) toman `m_mutex`, y los métodos privados (`evaluate`, `run`, `expand`, `display`) asumen que el lock ya está tomado.
2. **Sin estado mutable compartido en consultas:** antes `m_active` era miembro de la clase; ahora `Cache` y `ActiveSet` se crean **locales en la pila** por cada llamada (`value`, `text`, `table_view`). Así una consulta nunca ensucia a otra.
3. **`TableView` como snapshot seguro:** `table_view()` toma `m_mutex`, evalúa todas las celdas no vacías y devuelve un `TableView` autocontenido (vector ordenado por `(row, col)` sin referencia colgante a `Sheet`). Por eso `print_table()` puede soltar el mutex antes de escribir en `std::ostream` y no hay deadlock ni carrera aunque otro hilo modifique o destruya la hoja después.
4. **Copia y movimiento seguros:** los constructores y `assign_from()` en `Sheet` bloquean `other.m_mutex` (o `std::scoped_lock(this->m_mutex, other.m_mutex)` para evitar deadlocks si dos hilos se copian entre sí). `ExprTree` hace lo mismo en su constructor de copia y `swap()`.

### Qué código mostrar
* **`containers/spreadsheet/spreadsheet.h` — `assign_from()` (líneas 226-230) y `value()` (líneas 272-278):** lock único en entrada y estado local (`Cache`, `ActiveSet`).
* **`containers/spreadsheet/spreadsheet.h` — `table_view()` y `print_table()` (líneas 335-370):** construcción del snapshot bajo `m_mutex` y validación con `visual::check_table_bounds`.

---

## 5. Otras preguntas frecuentes posibles del profesor

| Posible pregunta | Qué responder | Dónde mostrarlo |
|---|---|---|
| **¿Cómo detecta ciclos y qué pasa si hay una cadena muy larga sin ciclo?** | `ActiveSet` (`std::unordered_set`) guarda las celdas en evaluación en $O(1)$ amortizado. Si la clave ya está, lanza `#CICLO`; si la cadena supera `expr_max_depth` (`512`) sin repetirse, lanza `#LIMITE`. En ambos casos el `catch` limpia `active` al retroceder. | `Sheet::evaluate()` (`spreadsheet.h:199-214`) |
| **¿Cómo evita recalcular mil veces una celda en grafos en diamante (`D = B+C`, `B = A+1`, `C = A+2`)?** | Cada consulta crea un `Cache` temporal (`Traits::Cache`, por defecto `HashTable`, configurable desde `SheetTraits` a `std::unordered_map`). La primera vez que se calcula `A`, se guarda en `cache`; la segunda sale en $O(\log n)$ o $O(1)$. | `SheetTraits` (`traits.h:150-162`) y `Sheet::evaluate()` (`spreadsheet.h:190-210`) |
| **¿Por qué `evaluate()`, `clone_subtree()` y `destroy_subtree()` son iterativos?** | Una suma larga como `=1+1+...+1` genera un AST degenerado hacia la izquierda de miles de nodos. Hacerlos iterativos con un `std::vector` explícito (y despacho por tablas en `evaluate()`) evita un *stack overflow* al evaluar, copiar o destruir el árbol. | `ExprTree::evaluate()` (`exprtree.h:411-542`), `clone_subtree()` (`exprtree.h:352-371`), `destroy_subtree()` (`exprtree.h:43-53`) |
| **¿Cómo evita que `"A01"` y `"A1"` se dupliquen o que imprimir `XFD1048576` agote la RAM?** | `normalize()` canonicaliza vía `split()` + `name_of()` (`A01` $\rightarrow$ `A1`). Para imprimir, `TableView` solo almacena celdas no vacías (disperso) y `visual::check_table_bounds` rechaza tablas de más de `100'000` celdas (`std::length_error`) sin reservar matriz densa. | `Sheet::normalize()` (`spreadsheet.h:90-95`) y `visual::print_table()` (`visualization.h:448-473`) |
| **¿Cómo evita `inf`/`nan` o problemas de idioma (`,` vs `.`) en números?** | `ExprOps::to_number()` usa `std::from_chars` directo sobre `Number` y valida `std::isfinite` (rechaza `"1e309"`, `"inf"`, `"nan"`, `"0x10"`). `checked_number()` lanza `#NUM` si `+`, `-`, `*`, `/`, `^` producen no finito, y `ExprValue::str()` fija `std::locale::classic()`. | `ExprValue::str()` y `ExprOps::to_number()` (`exprvalue.h:51-106`) |

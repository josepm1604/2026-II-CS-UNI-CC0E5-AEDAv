# Hoja de cálculo de texto (mini Excel) con las estructuras del proyecto

Archivo propuesto: `containers/spreadsheet/spreadsheet.h` (más `DemoSpreadsheet` en `Demos.cpp` y la entrada `spreadsheet` en `main.cpp`).

Estructuras que se reutilizan: `HashTable` (`containers/hashing/hashtable.h`), `BinaryTree` / `BinaryTreeNode` (`containers/trees/binarytree.h`, `GeneralNode.h`), iteradores `PostOrder` (`binarytreeiterator.h`), `Vector` (`vector.h`), `MerkleTree` (`merkletree.h`) y `visualization.h` para dibujar árboles.

Este documento explica qué se quiere construir, qué estructura resuelve cada problema, cómo codificarlo paso a paso, qué lógica sigue, qué imprime y cómo se usa.

---

## 1. Qué se quiere construir

Un programa de consola donde el usuario escribe celdas como en Excel:

```
> A1 = 10
> A2 = 5
> A3 = (A1 + A2) * 2
> B1 = SUMA(A1:A3)
> print
```

y la hoja calcula los valores, soporta **paréntesis**, **precedencia de operadores**, **funciones básicas** (`SUMA`, `PROM`, `MAX`, `MIN`), **referencias a otras celdas**, y **recalcula en cascada** cuando una celda cambia.

El objetivo académico es que cada estructura de datos tenga un trabajo real y justificable:

| Problema | Estructura | Por qué |
|---|---|---|
| Guardar las celdas por nombre (`A1`, `B7`) | `HashTableOf<std::string, Cell>` | Búsqueda en O(log n) y recorrido ordenado gratis (`HashTableOf` es un mapa sobre AVL, ver `containers/aliases.h`) |
| Representar una fórmula | `BinaryTree` como AST | Cada operador es un nodo; los paréntesis cambian la forma del árbol |
| Evaluar una fórmula | Iterador `PostOrder` | Hijos primero, operador después |
| Pila de operadores / pila de valores | `Vector` (`push_back` / `pop_back`) | Es una pila |
| Saber a quién recalcular | `HashTableOf<std::string, VectorOf<std::string>>` | Mapa "celda → celdas que dependen de ella" |
| Verificar integridad de la hoja | `MerkleTree` | Un hash raíz que resume toda la hoja y detecta qué celda cambió |

---

## 2. Conceptos clave

### 2.1 Celda

Una celda tiene un **texto original** (lo que escribió el usuario), una **fórmula parseada** (si empieza con `=` o contiene operadores) y un **valor calculado**.

```cpp
struct Error { std::string code; };
using CellValue = std::variant<double, std::string, Error>;

struct Cell {
    std::string source;
    CellValue value;
    std::vector<std::string> deps;
};
```

`Error` permite mostrar `#DIV/0`, `#REF`, `#CICLO`, `#SYNTAX` en la hoja sin lanzar excepciones.

### 2.2 AST (árbol de sintaxis abstracta)

Una fórmula como `(A1 + A2) * 2` se convierte en un árbol binario:

```
        *
       / \
      +   2
     / \
    A1  A2
```

Observa que **los paréntesis no aparecen**: ya cumplieron su trabajo al forzar que `+` quede debajo de `*`. Sin paréntesis, `A1 + A2 * 2` da otro árbol:

```
      +
     / \
    A1  *
       / \
      A2  2
```

Esa es la idea central: **el paréntesis y la precedencia se resuelven al construir el árbol; evaluar luego es mecánico**.

### 2.3 Evaluación con PostOrder

PostOrder visita hijo izquierdo, hijo derecho y por último el nodo. Para `(A1 + A2) * 2` con `A1=10`, `A2=5` visita `A1, A2, +, 2, *`, que es exactamente el orden en que hay que calcular. Con una pila de valores:

```
visita A1  → pila: [10]
visita A2  → pila: [10, 5]
visita +   → saca 5 y 10, mete 15       → [15]
visita 2   → pila: [15, 2]
visita *   → saca 2 y 15, mete 30       → [30]
```

Resultado: `30`.

### 2.4 Grafo de dependencias

Si `A3 = A1 + A2` y `B1 = SUMA(A1:A3)`, entonces:

```
A1 → [A3, B1]
A2 → [A3]
A3 → [B1]
```

Al cambiar `A1` hay que recalcular `A3` y `B1`, **en orden** (`A3` antes que `B1`, porque `B1` usa `A3`). Eso es un recorrido DFS sobre el grafo, y detectar un ciclo (`A1 = B1`, `B1 = A1`) es encontrar un nodo que ya está "en proceso" durante ese DFS.

---

## 3. Etapas de procesamiento de una fórmula

```
texto  ──►  Tokenizer  ──►  Parser  ──►  AST  ──►  Evaluador  ──►  valor
"=(A1+2)*3"   [tokens]     (recursivo)   (árbol)    (PostOrder)      39
```

### 3.1 Tokenizer

Convierte el texto en una lista de tokens. Tipos:

| Token | Ejemplos |
|---|---|
| `Number` | `10`, `3.14` |
| `Ref` | `A1`, `AB12` |
| `Ident` (función) | `SUMA`, `MAX` |
| `Op` | `+ - * / ^` |
| `LParen`, `RParen` | `(` `)` |
| `Comma`, `Colon` | `,` `:` |
| `End` | fin de entrada |

```cpp
enum class Tok { Number, Ref, Ident, Op, LParen, RParen, Comma, Colon, End };

struct Token {
    Tok type;
    std::string text;
    double number = 0;
};

VectorOf<Token> tokenize(const std::string& s);
```

Regla simple: se recorre el string; si es dígito se lee el número completo; si es letra se lee letras y luego dígitos (si hay dígitos es `Ref`, si no es `Ident`); el resto son símbolos de un carácter.

### 3.2 Parser por descenso recursivo

La gramática refleja la precedencia. Cada nivel llama al siguiente más fuerte:

```
expr    := term   (('+' | '-') term)*
term    := power  (('*' | '/') power)*
power   := unary  ('^' power)?
unary   := '-' unary | primary
primary := NUMBER
         | REF (':' REF)?
         | IDENT '(' args ')'
         | '(' expr ')'
args    := expr (',' expr)*
```

Los paréntesis aparecen en `primary`: cuando se ve `(`, se llama otra vez a `expr` desde cero y se exige `)`. Por eso una expresión entre paréntesis queda como un subárbol completo que se comporta como una hoja para el nivel superior.

Esqueleto:

```cpp
struct ExprNode {
    enum class Kind { Number, Ref, Range, Binary, Unary, Call } kind;
    double number = 0;
    std::string text;
    std::vector<ExprNode*> children;
};

class Parser {
    VectorOf<Token> m_tokens;
    std::size_t m_pos = 0;

    const Token& peek() const;
    Token take();
    bool accept(Tok type, std::string_view text = {});

    ExprNode* expr();
    ExprNode* term();
    ExprNode* power();
    ExprNode* unary();
    ExprNode* primary();

public:
    explicit Parser(VectorOf<Token> tokens);
    ExprNode* parse();
};
```

Ejemplo de `expr()`:

```cpp
ExprNode* Parser::expr() {
    ExprNode* left = term();
    while (peek().type == Tok::Op && (peek().text == "+" || peek().text == "-")) {
        std::string op = take().text;
        ExprNode* right = term();
        left = make_binary(op, left, right);
    }
    return left;
}
```

`term()` es igual pero con `*` y `/` y llamando a `power()`. `primary()` para paréntesis:

```cpp
if (accept(Tok::LParen)) {
    ExprNode* inner = expr();
    if (!accept(Tok::RParen)) throw SyntaxError("falta )");
    return inner;
}
```

Como el AST se arma con punteros hijos, hay dos formas de integrarlo con el proyecto:

- **Opción A (recomendada para empezar):** `ExprNode` propio con vector de hijos (soporta funciones con N argumentos).
- **Opción B (para reutilizar más):** limitar el AST a nodos binarios y reutilizar `BinaryTreeNode<ExprValue>` con sus iteradores `PostOrder`. Las funciones `SUMA(a, b, c)` se encadenan como `SUMA(a, SUMA(b, c))` o se aplanan a un rango. Es la opción que mejor demuestra la reutilización de los iteradores sin pila que ya tienes.

### 3.3 Evaluador

Se recorre el AST en PostOrder con una pila de valores (`VectorOf<double>`):

```cpp
CellValue Sheet::evaluate(const ExprNode* root) {
    VectorOf<double> stack;
    for (const ExprNode* n : postorder(root)) {
        switch (n->kind) {
        case Kind::Number: stack.push_back(n->number, Ref{}); break;
        case Kind::Ref:    stack.push_back(numeric_value(n->text), Ref{}); break;
        case Kind::Unary:  apply_unary(stack, n->text); break;
        case Kind::Binary: apply_binary(stack, n->text); break;
        case Kind::Call:   apply_call(stack, n->text, n->children.size()); break;
        case Kind::Range:  expand_range(stack, n->text); break;
        }
    }
    return stack.back();
}
```

Reglas de error:

- División entre 0 → `Error{"#DIV/0"}`.
- Referencia a celda inexistente → se trata como 0 o `#REF` (decisión de diseño; se sugiere `#REF`).
- Si cualquier operando es `Error`, el resultado es ese mismo `Error` (se propaga).

### 3.4 Funciones y rangos

| Función | Significado |
|---|---|
| `SUMA(a, b, ...)` | suma de todos los argumentos |
| `PROM(a, b, ...)` | promedio |
| `MAX(...)` / `MIN(...)` | máximo / mínimo |
| `CONTAR(...)` | cantidad de valores numéricos |

Un rango `A1:A3` se expande en tiempo de evaluación a las celdas `A1, A2, A3` (misma columna) o al rectángulo `A1:B3` (filas y columnas). Para esto basta generar los nombres (`"A" + to_string(i)`) y buscarlos con `find`.

---

## 4. La hoja: `Sheet`

```cpp
class Sheet {
    HashTableOf<std::string, Cell> m_cells;
    HashTableOf<std::string, VectorOf<std::string>> m_dependents;

public:
    void set(const std::string& name, const std::string& source);
    CellValue get(const std::string& name) const;
    void clear(const std::string& name);
    void print(std::ostream& os) const;
    std::string root_hash() const;
};
```

### 4.1 `set(name, source)`

Lógica completa:

1. Si `source` empieza con `=` o contiene operadores/paréntesis, se trata como fórmula; si no, se intenta como número; si no, como texto.
2. Se tokeniza y se parsea. Si falla → la celda guarda `Error{"#SYNTAX"}`.
3. Se recolectan las referencias del AST (`deps`).
4. Se quitan las dependencias antiguas de esa celda en `m_dependents`.
5. Se registran las nuevas: por cada `d` en `deps`, `m_dependents[d].push_back(name)`.
6. Se detecta ciclo (DFS desde `name` por `m_dependents`; si se vuelve a `name` hay ciclo → `Error{"#CICLO"}`).
7. Se recalcula `name` y todas sus dependientes en orden topológico.

### 4.2 Recálculo en cascada

```cpp
void Sheet::recalc(const std::string& start) {
    VectorOf<std::string> order = topological_order_from(start);
    for (const std::string& name : order)
        m_cells[name].value = evaluate(m_cells[name].ast);
}
```

`topological_order_from` hace un DFS por `m_dependents` y agrega cada nodo **después** de visitar a sus dependientes; luego se invierte el resultado. Así `A3` queda antes que `B1`.

### 4.3 Integración con el Merkle Tree

Cada celda se serializa como `"A1=10"`, `"A3=(A1+A2)*2→30"`, ordenadas por nombre (`for (auto& [k, c] : m_cells)` ya las entrega ordenadas por clave). Se construye un `MerkleOf<std::string>` con esos strings:

```cpp
std::string Sheet::root_hash() const {
    std::vector<std::string> blocks;
    for (const auto& entry : m_cells)
        blocks.push_back(entry.first + "=" + entry.second.source + "→" + to_text(entry.second.value));
    MerkleOf<std::string> tree(blocks.begin(), blocks.end());
    return tree.root_hash();
}
```

Usos:

- `hash` muestra la raíz actual. Si cambias una sola celda, la raíz cambia.
- `diff <hash_anterior>` permite saber que la hoja cambió sin comparar celda por celda.
- `proof A3` genera la prueba de que `A3` pertenece a la hoja con esa raíz (`tree.proof(i)` y `MerkleOf::verify`).

---

## 5. Interfaz: REPL de texto

`main` lee líneas y las despacha:

| Comando | Efecto |
|---|---|
| `A1 = 10` | asigna número |
| `A3 = (A1+A2)*2` | asigna fórmula |
| `B1 = SUMA(A1:A3)` | función con rango |
| `show A3` | muestra fórmula, valor y dependencias |
| `ast A3` | dibuja el AST con `visualization.h` |
| `deps A1` | muestra de quién depende y quién depende de A1 |
| `print` | dibuja la hoja como tabla |
| `hash` | raíz Merkle de la hoja |
| `proof A3` | prueba Merkle de la celda y su verificación |
| `del A1` | borra una celda y recalcula dependientes |
| `help` / `exit` | ayuda / salir |

Esqueleto del bucle:

```cpp
void DemoSpreadsheet() {
    Sheet sheet;
    std::string line;
    while (std::cout << "> ", std::getline(std::cin, line)) {
        if (line == "exit") break;
        run_command(sheet, line, std::cout);
    }
}
```

Se registra en `main.cpp` como `{"spreadsheet", DemoSpreadsheet}`. Además se recomienda un `DemoSpreadsheetScript` que ejecute una lista fija de comandos sin leer `stdin`, para la sustentación.

---

## 6. Qué imprimiría (ejemplo de sesión)

Salida de ejemplo; el formato exacto depende de cómo se codifique `print`.

```
> A1 = 10
> A2 = 5
> A3 = (A1 + A2) * 2
> B1 = SUMA(A1:A3)
> B2 = PROM(A1, A2, A3)
> print
     |      A |      B |
-----+--------+--------+
   1 |     10 |     45 |
   2 |      5 |     15 |
   3 |     30 |        |
```

`B1 = 10 + 5 + 30 = 45` y `B2 = (10 + 5 + 30) / 3 = 15`.

```
> show A3
A3
  fuente : (A1 + A2) * 2
  valor  : 30
  usa    : A1, A2
  usada por : B1, B2
```

```
> ast A3
        *
       / \
      +   2
     / \
    A1  A2
```

(se dibuja con el mismo `print_tree` de `visualization.h`).

Recálculo en cascada:

```
> A1 = 20
recalculadas: A3, B1, B2
> print
     |      A |      B |
-----+--------+--------+
   1 |     20 |     75 |
   2 |      5 |     25 |
   3 |     50 |        |
```

Precedencia frente a paréntesis:

```
> C1 = 2 + 3 * 4
> C2 = (2 + 3) * 4
> print
...
   1 |     ... |     14 |
   2 |     ... |     20 |
```

Errores:

```
> D1 = 5 / 0
> D2 = D1 + 1
> D3 = (1 + 2
> E1 = E2 + 1
> E2 = E1 + 1
> print
...
D1 → #DIV/0
D2 → #DIV/0
D3 → #SYNTAX (falta ')')
E2 → #CICLO
```

Integridad con Merkle:

```
> hash
raiz: 9f3a1c...e2
> A2 = 6
> hash
raiz: 41bd07...7a        (cambió)
> proof A3
prueba de A3 (3 pasos):
  hermano der  7c1e...
  hermano izq  b04a...
  hermano der  22ff...
verificacion contra raiz 41bd07...7a: OK
```

---

## 7. Cómo codificarlo (orden recomendado)

1. **`Tokenizer`**: función `tokenize` + un demo que imprima los tokens de `=(A1+2)*3`.
2. **`ExprNode` + `Parser`**: `expr/term/power/unary/primary`. Probar con `ast` que el árbol sale correcto (sobre todo `2+3*4` vs `(2+3)*4`).
3. **Evaluador** para números y operadores, sin celdas. Probar que `(2+3)*4 = 20`.
4. **`Sheet` con `HashTable`**: `set`, `get`, referencias simples (`A1`) sin dependencias todavía.
5. **Dependencias y recálculo**: `m_dependents`, orden topológico, detección de ciclos.
6. **Funciones y rangos**: `SUMA`, `PROM`, `MAX`, `MIN`, `A1:A3`.
7. **Errores** propagados (`#DIV/0`, `#REF`, `#SYNTAX`, `#CICLO`).
8. **`print`** como tabla (calcular columnas y filas máximas, rellenar vacíos).
9. **Merkle**: `hash` y `proof`.
10. **REPL** y registro en `main.cpp`.

Cada paso es compilable y demostrable por separado, así que el trabajo avanza en incrementos verificables.

---

## 8. Complejidad

| Operación | Costo |
|---|---|
| Buscar / insertar celda | O(log n) (AVL) |
| Tokenizar / parsear fórmula de longitud L | O(L) |
| Evaluar un AST de k nodos | O(k) + búsquedas O(log n) por referencia |
| Recalcular tras cambiar una celda | O(d · k log n), con d = celdas afectadas |
| Detectar ciclo | O(d) |
| Raíz Merkle de n celdas | O(n) |
| Prueba Merkle | O(log n) |

---

## 9. Preguntas típicas y respuestas

**¿Por qué un árbol para las fórmulas y no evaluar directamente?**
Porque el árbol separa *entender* la fórmula de *calcularla*. Se parsea una sola vez y se evalúa muchas veces al recalcular, además de poder extraer las dependencias del mismo árbol.

**¿Dónde se manejan los paréntesis?**
En `primary()` del parser: `(` reinicia el análisis con `expr()` y exige `)`. Solo existen durante el parseo; el AST ya no los contiene.

**¿Por qué el `HashTable` es un AVL?**
Porque el proyecto lo implementa como mapa ordenado. Aquí es una ventaja: `print` y el Merkle necesitan las celdas en orden estable.

**¿Para qué sirve el Merkle en una hoja?**
Para verificar integridad y detectar cambios con un solo hash, y para demostrar que una celda concreta pertenece a una versión de la hoja sin enviar toda la hoja.

**¿Cómo se evita el recálculo innecesario?**
Con `m_dependents`: solo se reevalúan las celdas alcanzables desde la celda modificada, en orden topológico.

---

## 10. Extensiones posibles

- Texto y concatenación (`&`), `SI(cond, a, b)` y comparaciones.
- Copiar fórmulas con referencias relativas (`$A$1` absoluto vs `A1` relativo).
- Guardar y cargar la hoja con `operator<<` / `operator>>` (ya existen para el `HashTable`).
- Deshacer / rehacer con un `Vector` de comandos o con raíces Merkle como "versiones".
- Recorrido de la hoja con un `Heap` ordenando celdas por nivel de dependencia.

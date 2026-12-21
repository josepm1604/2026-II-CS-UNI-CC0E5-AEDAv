# Hoja de cálculo (`Sheet`) con AST (`ExprTree`): cómo está implementada

Archivos:

| Archivo | Contenido |
|---|---|
| `containers/spreadsheet/exprvalue.h` | `ExprError`, `ExprValue`, `ExprItem` y `ExprOps` (operadores y funciones por tabla) |
| `containers/spreadsheet/exprtree.h` | `ExprTree`: tokenizer, parser que construye el AST y evaluación iterativa con despacho por tablas y cortocircuito en `SI` |
| `containers/spreadsheet/spreadsheet.h` | `Sheet`: celdas, rangos, detección de ciclos/límite, `TableView` disperso, mutex y persistencia |
| `containers/core/traits.h` | `ExprTreeTraits` y `SheetTraits` |
| `containers/core/traversalops.h` | `ExprTraversalOps`, `SheetTraversalOps` y `VisualOp` |
| `containers/core/visualization.h` | `print_table`, `max_table_cells` y `check_table_bounds` |
| `containers/aliases.h` | `ExprTreeOf<>` y `SheetOf<>` |
| `containers/core/GeneralNode.h` | Cadenas entre comillas al guardar |
| `Demos.cpp` | `DemoSheet` (`./main sheet`) y `DemoSheetStepByStep` (`./main sheet-steps`) |

> `docs/07_spreadsheet.md` fue la **propuesta**. De ella se implementó el AST sobre el árbol binario del proyecto, evaluado de forma iterativa con pila explícita y cortocircuito en `SI`. No se implementaron el grafo de dependencias, los valores guardados ni Merkle: la hoja guarda solo el texto de cada celda y construye el AST cada vez que se pide un valor.

---

## 1. Qué hace

```cpp
#include "containers/aliases.h"

SheetOf<> hoja;                       // Sheet<SheetTraits<double>>
hoja.set("A1", "10");                 // número
hoja.set("A2", "20");
hoja.set("C1", "Notas");              // texto
hoja.set("B1", "=(A1+A2)*2");         // fórmula: empieza con '='
hoja.set("B2", "=SUMA(A1:A2, 5)");    // función con rango

hoja.value("B1");                     // 60       (lanza SheetError si hay error)
hoja.text("B2");                      // "35"     (lo que se muestra; nunca lanza)
hoja.formula("B1").print_tree(std::cout);   // dibuja el AST
hoja.print(std::cout);                // tabla

std::ofstream("hoja.txt") << hoja;    // guardar
std::ifstream("hoja.txt") >> hoja;    // leer
```

Se incluye `aliases.h` y no solo `spreadsheet.h`: los headers incluyen únicamente lo que usan directamente, y `HashTable`, `AVLTree` y `Vector` solo aparecen en los traits por defecto.

| Soporta | Detalle |
|---|---|
| Operadores | `+ - * / ^`, comparaciones (`= <> < > <= >=`), con `+` y `-` unarios |
| Precedencia | `^` > `*` `/` > `+` `-` > comparaciones; `^` asocia a la derecha (`2^3^2 = 512`) |
| Paréntesis | Anidados (con `DepthGuard` de 1 nivel por paréntesis, límite `512`); deciden la forma del AST y no generan nodos |
| Referencias | `A1`, `ab12`, `A01` (se canonicalizan a `A1`), columnas en base 26 (`Z`, `AA`, …) |
| Funciones | `SUMA`, `PROM`, `MAX`, `MIN`, `CONTAR`, `SI` (con cortocircuito), `CONCAT`, `LARGO`, con argumentos y rangos `A1:B3` |
| Errores | `#DIV/0`, `#REF`, `#CICLO`, `#LIMITE`, `#NAME`, `#SYNTAX`, `#VALUE`, `#NUM` |
| Cascada | Cambiar `A1` cambia todo lo que depende de ella, porque nada se guarda calculado |
| Persistencia | `<<` / `>>` con el formato `[(celda,texto),...]` de los demás contenedores |
| Concurrencia | Cada método público toma el mutex de `LockableOp`; `table_view()` devuelve un snapshot autocontenido y copia/movimiento bloquean los mutexes |

---

## 2. Las piezas de lego

Ninguna de las dos clases implementa una estructura desde cero: se arman con piezas del proyecto, elegidas por traits.

```mermaid
classDiagram
    direction TB
    class SheetTraits {
        number_type
        Cells = HashTable~string,string~
        Formula = ExprTree~ExprTreeTraits~
        Cache = HashTable~string,Value~
        Sequence~U~ = Vector
    }
    class ExprTreeTraits {
        number_type
        value_type = ExprItem
        Node = BinaryTreeNode~ExprItem~
        ForwardIterator = PostOrder
        Sequence~U~ = Vector
    }
    class Sheet~Traits, Ops~ {
        -Cells m_cells
        +set() remove() value() text() formula()
        +table_view() print_table() print()
        +write_stream() read_stream()
    }
    class ExprTree~Traits, Ops~ {
        -size_t m_size
        +ExprTree(formula)
        +evaluate(resolve, expand) Value
        +to_number()
    }
    class BinaryTreeBase~Traits, Ops~ {
        #Node* m_root
        +PostOrder() PreOrder() InOrder()
        +tree_view()
    }
    class ExprTraversalOps {
        CallOp, RCallOp, FirstThatOp, RFirstThatOp
        PrintableOp, VisualOp, LockableOp
    }
    class SheetTraversalOps {
        PrintableOp, ReadableOp, VisualOp, LockableOp
    }
    class HashTable { -AVLTree m_tree }
    class AVLTree { PrintableOp, ReadableOp }

    SheetTraits ..> Sheet : configura
    ExprTreeTraits ..> ExprTree : configura
    SheetTraversalOps <|-- Sheet : Ops
    BinaryTreeBase <|-- ExprTree
    ExprTraversalOps <|-- BinaryTreeBase : Ops
    Sheet *-- HashTable : m_cells
    HashTable *-- AVLTree
    Sheet ..> ExprTree : crea uno por fórmula
```

| Pieza | Rol | Dónde |
|---|---|---|
| `BinaryTreeBase` | Raíz, copia, destrucción, altura, iteradores, `tree_view` | `binarytree.h` |
| `BinaryTreeNode<ExprItem>` | Nodo del AST: `m_pChild[2]`, `m_pParent` | `binarytree.h` |
| Iterador `PostOrder` | Recorre hijos antes que el padre: el orden en que se calcula | `binarytreeiterator.h` |
| `destroy` | Libera un subárbol (para no tener fugas si la fórmula falla a medio leer) | `binarytreeiterator.h` |
| `ExprTraversalOps` | Mixins: `call`, `first_that`, `operator<<`, `print_tree`, mutex | `traversalops.h` |
| `HashTable<string,string>` | Celdas: nombre → texto | `hashtable.h` |
| `AVLTree` + `PrintableOp`/`ReadableOp` | Orden de las celdas y persistencia | `avl.h`, `traversalops.h` |
| `Vector` | Tokens, pila de evaluación, argumentos y pila de ciclos | `vector.h` |
| `LockableOp` | Mutex de la hoja | `traversalops.h` |

`ExprTree` se arma igual que `MerkleTree`: hereda de `BinaryTreeBase`, no usa `insert` de un BST (el orden lo da la gramática, no un comparador) y enlaza los nodos a mano.

### 2.1 Traits

```cpp
template <typename Number = double, template <typename> typename SequenceType = VectorTraits>
struct ExprTreeTraits {
    using number_type = Number;
    using value_type = ExprItem<Number>;
    using Node = BinaryTreeNode<value_type>;
    using ForwardIterator = BinaryTreeIterator<const Node, TreeOrder::PostOrder>;
    using BackwardIterator = BinaryTreeIterator<const Node, TreeOrder::PostOrder, true>;
    template <typename U> using Sequence = Vector<SequenceType<U>>;
};

template <typename Number = double,
          typename CellsType = HashTable<HashTableTraits<std::string, std::string>>,
          template <typename> typename SequenceType = VectorTraits,
          typename FormulaType = ExprTree<ExprTreeTraits<Number, SequenceType>>,
          typename CacheType = HashTable<HashTableTraits<std::string, typename FormulaType::Value>>>
struct SheetTraits {
    using number_type = Number;
    using Cells = CellsType;
    using Formula = FormulaType;
    using Cache = CacheType;
    template <typename U> using Sequence = Vector<SequenceType<U>>;
};
```

- `ForwardIterator` es `PostOrder`, igual que en `MerkleTreeTraits`. Así `begin()`/`end()`, y por lo tanto `operator<<` y `call`, recorren el AST en el orden de evaluación.
- `Sequence` es una plantilla de alias porque se necesitan secuencias de varios tipos (`Token`, `Number`, `Sequence<Number>`, `std::string`).
- Cada pieza se cambia desde los traits, sin tocar las clases. Por ejemplo, `Sheet<SheetTraits<long double>>` calcula con más precisión, y otro `FormulaType` reemplaza el AST.

### 2.2 `ExprItem`: el valor de cada nodo

```cpp
template <typename N> struct ExprItem {
    enum class Kind { Number, String, Ref, Range, Negate, Binary, List, Call };
    Kind kind = Kind::Number;
    std::string text;   // "+", "<=", "A1", "2", "Hola", "SUMA", ",", "A1:B3"
    N number{};         // solo para Kind::Number
};
```

| `Kind` | Ejemplo | Hijos | Al evaluar |
|---|---|---|---|
| `Number` | `2` | 0 | apila `Value(2)` |
| `String` | `"Hola"` | 0 | apila `Value("Hola")` |
| `Ref` | `A1` | 0 | apila `resolve("A1")` |
| `Range` | `A1:B3` | 0 | en argumento de función expande sus valores; fuera de agregadas exige 1 celda o `#VALUE` |
| `Negate` | `-` | 1 | encola `Op::Negate` y evalúa al hijo |
| `Binary` | `+ - * / ^ = <> < > <= >=` | 2 | encola `Op::Binary` y evalúa ambos hijos |
| `List` | `,` | 2 | encadena argumentos de una función (no se evalúa suelta) |
| `Call` | `SUMA`, `SI`, `CONCAT`, … | 0 o 1 | encola argumentos (o `SiBranch` con cortocircuito en `SI`) y `Op::Call` |

`operator<<` de `ExprItem` escribe solo `text`, y `ExprTree::print_node` lo usa para dibujar el árbol.

---

## 3. Recorrido de una consulta

```mermaid
flowchart TD
    U["value(&quot;b1&quot;)"] --> N["normalize_ref → B1"]
    N --> L["lock_guard(m_mutex) + Cache y ActiveSet locales"]
    L --> E["Sheet::evaluate(B1, cache, active)"]
    E --> CA{"¿en cache?"}
    CA -- sí --> RET["devuelve Value cacheado"]
    CA -- no --> F{"m_cells.find(B1)"}
    F -- no existe --> R["#REF"]
    F -- "no empieza con '='" --> X{"to_number"}
    X -- sí --> V["Value(número)"]
    X -- no --> TXT["Value(texto)"]
    F -- fórmula --> C{"¿B1 en active?"}
    C -- sí --> CI["#CICLO"]
    C -- no --> P["active.insert(B1)"]
    P --> T["ExprTree(&quot;(A1+A2)*2&quot;)<br/>tokenize + Parser → AST"]
    T --> EV["ExprTree::evaluate<br/>pila de tareas + tablas de despacho"]
    EV -- "hoja Ref A1:<br/>resolve(&quot;A1&quot;)" --> E
    EV -- "hoja Range:<br/>expand(&quot;A1:A3&quot;)" --> E
    EV --> POP["active.erase(B1) + cache[B1] = val"]
    POP --> RET
```

`ExprTree` no conoce la hoja. `Sheet` le pasa dos funciones (`resolve` para una celda y `expand` para un rango) que vuelven a llamar a `Sheet::evaluate`. Esa recursión recorre el grafo de dependencias en profundidad.

---

## 4. `ExprTree` paso 1: tokenizer

```cpp
enum class Tok { Number, Ref, Ident, Op, LParen, RParen, Comma, Colon, End };
struct Token { Tok type; std::string text; Number number; };
static Sequence<Token> tokenize(const std::string& s);
```

| Empieza con | Lee | Token |
|---|---|---|
| espacio | se salta | — |
| dígito o `.` | el número más largo (`to_number` con `used`), incluso `1e3` | `Number` |
| letra | letras y luego dígitos; con dígitos es celda, sin dígitos es función | `Ref` / `Ident` |
| `+ - * / ^` | 1 carácter | `Op` |
| `( ) , :` | 1 carácter | `LParen` `RParen` `Comma` `Colon` |
| otro | — | lanza `#SYNTAX` |

`(a1+A2)*2 - suma(B1:B3)`:

```
 (     A1    +    A2    )     *    2    -    SUMA    (     B1    :     B3    )     End
LPar  Ref   Op   Ref  RPar   Op  Num   Op  Ident   LPar  Ref  Colon  Ref  RPar   End
```

El último token siempre es `End`, así `peek()` nunca se sale del arreglo.

---

## 5. `ExprTree` paso 2: el parser construye el AST

`Parser` es una clase anidada de `ExprTree`. Tiene una función por nivel de precedencia; cada una llama a la del nivel siguiente, más fuerte, y **devuelve un subárbol**:

```
expr     := term    (('+' | '-') term)*         asociativa a la izquierda (bucle)
term     := power   (('*' | '/') power)*
power    := unary   ('^' power)?                asociativa a la derecha (recursión)
unary    := ('+' | '-') unary | primary
primary  := Number | Ref | '(' expr ')' | Ident '(' arguments? ')'
arguments:= argument (',' arguments)?           encadenada a la derecha
argument := Ref ':' Ref | expr
```

| Método | Rol |
|---|---|
| `peek(n)` `take()` `accept(t)` `expect(t)` `is_op(c)` | Mirar y consumir tokens |
| `make(item, left, right)` | Crea un nodo, cuelga los hijos y fija su `m_pParent` |
| `binary(op, l, r)` | `make` de un nodo `Binary` |
| `expr` `term` `power` `unary` `primary` | Un nivel de la gramática cada uno |
| `argument()` | Hoja `Range` si ve `Ref :`, o una expresión |
| `arguments()` | Cadena de nodos `,` |
| `run()` | `expr()` y exige que quede solo `End` (si no, `#SYNTAX`, por ejemplo con `1 2`) |

```cpp
Owned expr() {
    Owned left = term();
    while (is_op('+') || is_op('-')) {
        char op = take().text[0];
        left = binary(op, std::move(left), term());   // el árbol crece hacia arriba por la izquierda
    }
    return left;
}
```

### 5.1 Los paréntesis deciden la forma del árbol

`primary` ve `(` y llama de nuevo a `expr` **desde el nivel más bajo**, y lo que devuelve es un subárbol completo. Para el nivel del `*` ese subárbol es un operando más. El paréntesis no genera nodo. Salida real de `./main sheet-steps`:

```
(A1+A2)*2                         A1+A2*2
   *                                +
  ┌┴┐                              ┌┴┐
  + 2                             A1 *
 ┌┴─┐                               ┌┴┐
A1 A2                              A2 2
PostOrder: A1 A2 + 2 *            PostOrder: A1 A2 2 * +
```

### 5.2 `^` a la derecha y menos unario

```cpp
Owned power() {
    Owned base = unary();
    if (!is_op('^')) return base;
    take();
    return binary('^', std::move(base), power());   // 2^3^2 = 2^(3^2)
}
```

`unary` está por debajo de `power`, así que `-2^2` se lee como `(-2)^2 = 4`, igual que en Excel. El `+` unario no genera nodo.

### 5.3 Funciones con N argumentos en un árbol binario

Un nodo binario no puede tener N hijos. La solución es encadenar los argumentos con nodos `,` hacia la derecha: el nodo de la función tiene un solo hijo, que es la lista.

```
SUMA(A1:A3, 4, -1)

   SUMA                PostOrder: A1:A3  4  1  -  ,  ,  SUMA
    │
    ,                  pila:  [10,20,30]
   ┌┴──┐                      [10,20,30] [4]
 A1:A3 ,                      [10,20,30] [4] [1]
      ┌┴┐                     [10,20,30] [4] [-1]        ← Negate
      4 -                     [10,20,30] [4,-1]          ← ','
        │                     [10,20,30,4,-1]            ← ','
        1                     [63]                       ← SUMA
```

Un rango es una **hoja** `Range` con el texto `A1:A3`, no un nodo con dos hijos, porque no se evalúan `A1` y `A3` sueltas sino todo el rectángulo.

### 5.4 Sin fugas si la fórmula está mal

Mientras se construye, cada subárbol vive en un `Owned = std::unique_ptr<Node, Free>`, donde `Free` llama a `destroy` (el mismo que usa `BinaryTreeBase`). Si `expect(RParen)` lanza `#SYNTAX` con medio árbol construido, los `unique_ptr` de la pila de C++ liberan cada pedazo. Solo cuando `run()` termina bien, el constructor hace `m_root = ...release()`. `DemoSheet` prueba `(1+2`, `1 2`, `SUMA(A1:)`, `A1:A3` y `1+#`, y una compilación con AddressSanitizer no reporta fugas.

```cpp
Owned make(value_type item, Owned left = nullptr, Owned right = nullptr) {
    Owned node(new Node(std::move(item), Ref(-1)));   // si new lanza, left y right se liberan solos
    ++m_tree.m_size;
    for (bool side : {false, true}) {
        Owned& child = side ? right : left;
        if (child) child->m_pParent = node.get();
        node->m_pChild[side] = child.release();
    }
    return node;
}
```

---

## 6. `ExprTree` paso 3: evaluar con pila de tareas y despacho por tablas

```cpp
template <typename Resolve, typename Expand>
Value evaluate(Resolve&& resolve, Expand&& expand) const;
```

En lugar de recorrer en `PostOrder` con un `switch` monolítico (lo que impediría el cortocircuito de `SI` y dificultaría extender los casos), `ExprTree::evaluate()` usa una **pila explícita de tareas** (`EvalCtx` con `tasks` y `values`) y **despacho basado en tablas** (*Table-Driven Dispatch*) mediante dos arreglos `constexpr` indexados en $O(1)$:

1. `kind_handlers` (`std::array<KindHandler, 8>`): despacha según `ExprItem::Kind` (`Number`, `String`, `Ref`, `Range`, `Negate`, `Binary`, `List`, `Call`).
2. `task_handlers` (`std::array<TaskHandler, Task::Op::Count>`): despacha cada tarea pendiente (`Eval`, `Negate`, `Binary`, `SiBranch`, `ExpandRange`, `Call`).

```cpp
while (!ctx.tasks.empty()) {
    Task task = ctx.tasks.back();
    ctx.tasks.pop_back();
    if (!task.node) throw ExprError(ExprError::Syntax);
    task_handlers[static_cast<std::size_t>(task.op)](ctx, task);
}
```

Por su parte, los operadores y funciones viven en tablas `HashTable` dentro de `ExprOps` (`containers/spreadsheet/exprvalue.h`):

| Función auxiliar (`ExprOps`) | Hace |
|---|---|
| `apply(op, l, r)` (`binary_ops()`) | `+ - * / ^ = <> < > <= >=` con `#DIV/0`, `#VALUE` y `checked_number()` (`#NUM`) |
| `call(name, args)` (`functions()`) | `SUMA`, `PROM` (`#DIV/0` sin números), `MAX`/`MIN` (`0` sin números), `CONTAR`, `CONCAT`, `LARGO`; si no la conoce, `#NAME` |
| `to_number(text, out, start, used)` | `std::from_chars` directo sobre `Number` validando `std::isfinite`; la usan el tokenizer y la hoja |

*(El cortocircuito de `SI(cond, a, b)` se resuelve en `kind_handlers[Kind::Call]` + `task_handlers[Task::Op::SiBranch]`, evaluando únicamente la condición y encolando solo la rama ganadora).*

`=A1:A3` sola es `#SYNTAX`: la gramática solo admite rangos como argumento de una función. `=SUMA()` es válida y da 0. Evaluar un árbol vacío (por ejemplo, el que devuelve `formula()` para una celda sin fórmula) lanza `#SYNTAX`.

---

## 7. `Sheet`: celdas, ciclos y errores

### 7.1 Estado

```cpp
template <typename Traits, typename Ops = SheetTraversalOps> class Sheet : public Ops {
    Cells m_cells;   // "A1" -> "10", "B1" -> "=(A1+A2)*2"
    // m_mutex viene de LockableOp dentro de SheetTraversalOps
};
```

Solo se guarda el **texto**. No hay valor calculado ni AST guardado: se construye un `ExprTree` local cada vez que se evalúa una fórmula, y se destruye al terminar. Tanto `Cache` como `ActiveSet` (`std::unordered_set<std::string>`) se crean **locales por consulta** en `value()`, `text()` y `table_view()`.

### 7.2 Métodos privados

| Método | Hace |
|---|---|
| `to_number(text, out)` | Delega en `Formula::to_number`; exige el texto completo |
| `is_formula(s)` / `is_text(s)` | Empieza con `=` / no es fórmula ni número |
| `normalize(name)` | Mayúsculas; exige letras seguidas de dígitos o lanza `invalid_argument` |
| `split(name)` / `letters_of(col)` / `name_of(col,row)` | `"AB12"` ↔ `{28, 12}` (base 26 sin cero) |
| `expand(range, args)` | Recorre el rectángulo de `"A1:B3"` columna por columna y agrega las celdas numéricas; las vacías y las de texto se ignoran |
| `run(source)` | `Formula(source.substr(1)).evaluate(resolve, expand)` |
| `evaluate(name)` | Valor de una celda con detección de ciclos (§7.3) |
| `display(name)` | Texto a mostrar; convierte el error en su código |

### 7.3 Detección de ciclos con `ActiveSet` y memoización con `Cache`

```cpp
Value evaluate(const std::string& name, Cache& cache, ActiveSet& active) const {
    std::string key = normalize_ref(name);
    if (auto cached = cache.find(key); cached != cache.end()) return cached->second;
    auto it = m_cells.find(key);
    if (it == m_cells.end()) throw SheetError(SheetError::Ref);
    const std::string& source = it->second;
    if (!is_formula(source)) { /* número o texto; se guarda en cache */ }
    if (!active.insert(key).second) throw SheetError(SheetError::Cycle);
    if (active.size() > expr_max_depth) {
        active.erase(key);
        throw SheetError(SheetError::Limit);
    }
    try {
        Value value = run(source, cache, active);
        active.erase(key);
        cache.emplace(key, value);
        return value;
    } catch (...) {
        active.erase(key);
        throw;
    }
}
```

`active` (`ActiveSet`, un `std::unordered_set<std::string>` local por consulta) registra en $O(1)$ amortizado las celdas en evaluación: si una celda se pide mientras ya está en `active`, hay un ciclo (`#CICLO`).

```
D1 = "=D2"     D2 = "=D1+1"

evaluate(D1)  active = {D1}       AST de D1: (D2)
 └ resolve(D2) → evaluate(D2)  active = {D1, D2}   AST de D2: (+ D1 1)
    └ resolve(D1) → evaluate(D1)  D1 ya está → throw #CICLO
```

El `catch (...)` elimina `key` de `active` aunque haya error. `=A1+A1` no es un ciclo: `A1` ya salió de `active` (y quedó en `cache`) cuando se pide la segunda vez.

### 7.4 Errores

`SheetError` es un alias de `ExprError` (`std::runtime_error`). El error viaja como excepción desde lo más profundo de la recursión: `value()` lo deja salir, y `text()` y `print()` lo muestran como código.

| Código | Cuándo | Lo lanza |
|---|---|---|
| `#SYNTAX` | Carácter inválido, paréntesis sin cerrar, tokens sobrantes | `ExprTree` (tokenizer, parser) |
| `#DIV/0` | División por cero, `PROM` sin números | `ExprTree::apply` / `call` |
| `#NAME` | Función desconocida | `ExprTree::call` |
| `#VALUE` | Celda de texto en una operación; rango usado como número | `Sheet::evaluate` / `ExprTree::evaluate` |
| `#REF` | Celda vacía / referencia inválida | `Sheet::evaluate` / `normalize_ref` |
| `#CICLO` | Referencia circular | `Sheet::evaluate` |
| `#LIMITE` | Profundidad > `expr_max_depth` (`512`) | `Sheet::evaluate` / `Parser` |
| `#NUM` | Resultado aritmético no finito (`inf`/`nan`) | `ExprOps::checked_number` |

---

## 8. API pública y concurrencia

| Método | Hace | Mutex |
|---|---|---|
| `set(name, source)` | `m_cells[key] = source`; rechaza nombres inválidos y saltos de línea | sí |
| `remove(name)` | Borra la celda; `false` si no existía | sí |
| `value(name)` | Valor numérico; lanza `SheetError` | sí |
| `text(name)` | Número, texto, código de error o `""` | sí |
| `formula(name)` | Copia del AST de la celda (vacío si no es fórmula), para dibujarlo o recorrerlo | sí |
| `print(os)` | Tabla desde `A1` hasta la columna y fila máximas usadas | sí |
| `operator<<` / `operator>>` | Persistencia (§9) | sí |

**Regla:** los métodos públicos toman el mutex y los privados no. `std::mutex` no es recursivo: si `evaluate` lo tomara, la recursión `B1 → A1` se bloquearía a sí misma. El lock se toma una vez en la entrada y toda la recursión corre protegida sobre `Cache` y `ActiveSet` locales a la consulta.

```
hilo 1: value("B3") ── lock ──[ evaluate B3 → AST → A1, A2, A3 ... ]── unlock
hilo 2: set("E5","1") ──────────────── espera ──────────────────────── lock ─[ m_cells[E5] ]─ unlock
```

Cada `ExprTree` tiene su propio mutex (viene de `ExprTraversalOps`), pero como es local a una evaluación, nunca hay competencia por él.

`DemoSheet` lanza 4 hilos con 800 `set` y 800 `value` en paralelo y comprueba que `SUMA(E1:E800) == 800`.

---

## 9. Persistencia con los mixins

La hoja no tiene formato propio: delega en la HashTable, que delega en el AVL, que usa `PrintableOp` y `ReadableOp`.

```cpp
friend std::ostream& operator<<(std::ostream& os, const Sheet& sheet) {
    std::lock_guard lock(sheet.m_mutex);
    return os << sheet.m_cells;
}

friend std::istream& operator>>(std::istream& is, Sheet& sheet) {
    Cells loaded, cells;
    if (!(is >> loaded)) return is;                                  // formato inválido: no se toca la hoja
    try {
        for (const auto& [name, source] : loaded) {
            validate_source(source);                                 // rechaza saltos de línea, igual que set()
            cells[normalize(name)] = source;
        }
    } catch (const std::invalid_argument&) {                         // nombre como "12A", "A0" o texto con '\n'
        is.setstate(std::ios::failbit);
        return is;
    }
    std::lock_guard lock(sheet.m_mutex);
    sheet.m_cells = std::move(cells);                                // reemplazo de una sola vez
    return is;
}
```

```mermaid
flowchart LR
    S["Sheet::operator<<"] --> H["HashTable::operator<<"]
    H --> A["AVLTree (PrintableOp)"]
    A --> W["container_stream::write"]
    W --> G["GeneralNode::operator<< por cada celda"]
    G --> WF["write_field: si lleva , ) ( [ ] &quot; \\ → entre comillas"]
```

```
[(A1,40),(A2,20),(A3,30),(B1,"=(A1+A2)*2"),(B2,"=SUMA(A1:A3)"),(C1,Notas),(D1,=D2),(D3,"=A1/(A2-20)")]
```

Se guarda el texto de la fórmula, no el AST: al leerla, el AST se reconstruye la próxima vez que se pida el valor.

### 9.1 Cadenas entre comillas en `GeneralNode`

Antes, `read_field` leía una cadena hasta el primer delimitador, así que `(B2,=SUMA(A1,A3))` se cortaba en `=SUMA(A1`. Ahora:

- **Escribir** (`write_field`): si la cadena contiene `[ ] ( ) , " \` o empieza con espacio (`needs_quotes`), va entre `"…"` con `\"` y `\\` escapados. Si no, se escribe igual que antes.
- **Leer** (`read_field`): si el campo empieza con `"`, lee hasta la comilla de cierre y procesa los escapes. Si no hay comilla de cierre, marca `failbit`.

Las cadenas sin delimitadores no cambian, así que los demás contenedores escriben lo mismo que antes. `TestMap` (`./main hash`) lo prueba con la clave `R"( di "hola", \ (x) [y])"`.

---

## 10. Demos

| Comando | Qué muestra |
|---|---|
| `./main sheet` | Chequeos de fórmulas, funciones y errores; forma del AST en `PostOrder` (`(A1+A2)*2` → `A1 A2 + 2 *`); fórmulas inválidas → `#SYNTAX`; archivo `demo_sheet.txt`; 4 hilos |
| `./main sheet-steps` | Paso a paso con la tabla tras cada cambio, los AST dibujados de `(A1+A2)*2`, `A1+A2*2` y de una fórmula con funciones, la traza de la pila, la cascada, los errores, `<<` y `>>` |

---

## 11. Complejidad

| Operación | Costo |
|---|---|
| `set`, `remove` | O(log n): una operación del AVL |
| `value` de un número | O(log n) |
| `value` de una fórmula de k tokens | O(k) para tokenizar, O(k) para construir el AST, O(k) para recorrerlo; con memoización por consulta, cada celda referenciada se evalúa como máximo una vez por llamada |
| Rango de r celdas (con n celdas guardadas) | `min(O(r log n), O(n))` más la evaluación de las celdas no vacías dentro del rectángulo |
| Detección de ciclos | O(1) amortizado por referencia (`std::unordered_set`) |
| `<<` / `>>` | O(n) / O(n log n) |

## 12. Limitaciones conocidas

- **El AST no se guarda.** Se reconstruye en cada evaluación (aunque una misma celda ya no se re-evalúa varias veces dentro de la misma consulta gracias a la caché local). Guardarlo por celda ahorraría el tokenizado y el parseo, pero obligaría a invalidarlo y a cambiar `Cells` a `HashTable<string, Celda>` con su propio formato de persistencia.
- **Operaciones heredadas de `BinaryTreeBase`**: aunque crear, copiar, evaluar y destruir `ExprTree` ya es iterativo, métodos heredados como `height()` o `print_tree()` siguen siendo recursivos.
- **Validación perezosa de fórmulas**: `set()` y `read_stream()` aceptan fórmulas mal formadas como `"=1+"` (evaluando luego a `#SYNTAX`) para mantener consistencia en el round-trip `<<` / `>>`.
- **Celdas vacías vs ausentes y ceros iniciales**: una celda ausente da `#REF`, mientras `""` se trata como texto vacío (`#VALUE` en aritmética); todo texto decimal finito (p. ej. `"0012"`) se interpreta como número (`12`).
- Las funciones normales están en `ExprOps::functions()` (`containers/spreadsheet/exprvalue.h`), excepto `SI`, que vive en `ExprTree::evaluate()` para hacer cortocircuito.

---

## 13. Mejoras e inconsistencias corregidas en `spreadsheet.h`

1. **Validación consistente en `operator>>` y `set()` (`validate_source`)**:
   - Antes, `set()` rechazaba saltos de línea (`'\n'`), pero `operator>>` los aceptaba al cargar desde un stream.
   - Ahora ambos llaman a `validate_source(source)`; si el stream contiene `'\n'`, `operator>>` captura `std::invalid_argument`, marca `failbit` y deja la hoja intacta. Además usa `std::move(cells)` al reemplazar `m_cells`.

2. **Validación de fila `>= 1` y protección contra desbordamiento en `normalize()` / `split()`**:
   - Antes, `normalize("A0")` era aceptado aunque `print()` enumera filas desde `1`, y `split()` podía desbordar `int` en columnas largas o lanzar `std::out_of_range` vía `std::stoi`.
   - Ahora `split()` acumula columna y fila comprobando límites de `int` y exige `col >= 1` y `row >= 1`, lanzando `std::invalid_argument` si no se cumplen. `normalize()` invoca `split(name)` tras validar formato, garantizando estas invariantes en todas las entradas.
   - En `expand()`, si un rango dentro de una fórmula contiene una coordenada inválida (p. ej. `A0`), se captura `std::invalid_argument` y se traduce a `SheetError("#REF")` para que `text()` y `print()` lo muestren como error de hoja.

3. **Memoización por consulta en `evaluate()`, `value()`, `text()` y `print()`**:
   - Se introduce una caché local `Cache` (`std::unordered_map<std::string, Number>`) por cada operación pública protegida por `m_mutex` (`value`, `text`, `print`).
   - Cada evaluación exitosa (número o fórmula) guarda su resultado en `cache`, evitando la explosión exponencial $O(2^k)$ en grafos de dependencias en diamante y evitando recalcular celdas compartidas durante `print()`. Los errores (`SheetError`) no se cachean y se propagan normalmente tras limpiar `m_active`.

4. **Expansión adaptativa de rangos en `expand()`**:
   - Si el área del rectángulo `cols * rows` supera `m_cells.size()` (comparado de forma segura sin overflow mediante `cols > m_cells.size() / rows`), `expand()` recorre directamente `m_cells` en $O(n)$ filtrando las coordenadas dentro del rectángulo, en lugar de hacer `r` búsquedas en el árbol. Esto evita recorridos costosos en rangos grandes y dispersos como `SUMA(A1:ZZZ99999)`.

5. **Ancho dinámico de columnas en `print()`**:
   - `print()` precalcula los textos de la grilla (reutilizando el mismo `Cache`) y ajusta el ancho de columna al máximo entre `10`, los encabezados y el contenido más largo de las celdas, evitando que textos o números largos descuadren la tabla.

---

## 14. Correcciones y endurecimiento posteriores (`spreadsheet.h`, `exprtree.h`, `visualization.h`, `traversalops.h`, `traits.h`)

A partir de la revisión detallada de seguridad, semántica y concurrencia, se aplicaron las siguientes mejoras:

### 14.1 Canonicalización, rangos y semántica de funciones (`spreadsheet.h`, `exprtree.h`)
- **Canonicalización en `Sheet::normalize()` (`spreadsheet.h`)**: antes validaba con `split(name)` pero devolvía el texto original, haciendo que `"A1"` y `"A01"` fueran claves distintas en `m_cells`. Ahora devuelve `name_of(col, row)` (`"A01"` $\rightarrow$ `"A1"`). Además `Sheet::evaluate()` normaliza con `normalize_ref()`, que convierte `std::invalid_argument` en `SheetError::Ref` (`#REF`), unificando `value("A0")`, `text("A0")`, `formula("A0")` y `=A0`.
- **Orden determinista en `Sheet::expand()` (`spreadsheet.h`)**: la rama adaptativa que recorre `m_cells` ordena ahora las coincidencias por `(col, row)` antes de agregarlas, garantizando el mismo orden que la rama directa en `CONCAT` y sumas en coma flotante independientemente del tamaño de la hoja.
- **Rangos de texto y funciones agregadas (`spreadsheet.h`, `exprtree.h`)**: `expand()` usa `push_cell()` para aportar todas las celdas no vacías (incluyendo texto), permitiendo `CONCAT(A1:A2)` y `LARGO(A1:A1)` sobre texto. A cambio, `sum_of()`, `extremum_of()`, `count_numbers()` y `PROM` filtran por `is_number()` de forma uniforme tanto en argumentos directos como en rangos (`MAX`/`MIN` devuelven `0` sin números; `PROM` lanza `#DIV/0`). Un rango de más de una celda fuera de funciones agregadas (p. ej. en `SI` o `LARGO`) lanza `#VALUE`.
- **Cortocircuito en `SI` y errores no finitos (`exprtree.h`)**: `ExprTree::evaluate()` evalúa `SI(cond, a, b)` evaluando únicamente la rama elegida (`=SI(1=1, 1, 1/0)` $\rightarrow$ `1`). Se añadió `ExprError::Num` (`#NUM`) y `checked_number()` en `+`, `-`, `*`, `/`, `^`, `-` unario, `sum_of` y `PROM` para rechazar `inf`/`nan` (`=0^-1`, `=(-1)^0.5`, `=1e308*1e308`).

### 14.2 Parsing, `locale` y validación de entrada (`exprtree.h`, `spreadsheet.h`)
- **`to_number` con `std::from_chars` y `ExprValue::str` en locale clásico (`exprtree.h`)**: sustituye a `std::stold` para parsear directamente en `Number`, rechazar hexadecimales (`0x10`), `nan`/`inf`, espacios iniciales/finales en celdas de texto plano y desbordamientos como `"1e309"` (que en `double` producía `inf`).
- **Comillas escapadas en el lexer (`exprtree.h`)**: `tokenize()` procesa `\"` y `\\` dentro de literales de cadena.
- **Validación en `Sheet::validate_source()`, `split()` y `read_stream()` (`spreadsheet.h`)**: `validate_source` rechaza tanto `\n` como `\r`; `split()` exige `std::isupper` en columnas y `std::isdigit` en filas; `read_stream()` rechaza claves canónicas duplicadas (como `[(A1,1),(A01,3)]`) manteniendo validación perezosa de fórmulas (consistente con `set()`).

### 14.3 Robustez de pila y memoria (`exprtree.h`, `spreadsheet.h`, `visualization.h`)
- **Evaluación, clonado y destrucción iterativos (`exprtree.h`)**: `ExprTree::evaluate()`, `clone_subtree()`, `destroy_subtree()`, `~ExprTree()` y `reset()` son ahora iterativos (sin riesgo de desbordamiento de pila con árboles degenerados de miles de nodos).
- **Límites de profundidad separados de ciclos (`exprtree.h`, `spreadsheet.h`)**: `Parser` usa `DepthGuard` (`max_depth = 512`) solo cuando `power()`/`unary()` recursan y en `primary()`/`arguments()`, consumiendo 1 nivel por paréntesis. `Sheet::evaluate()` usa `ActiveSet = std::unordered_set<std::string>` ($O(1)$ amortizado) y distingue `#LIMITE` (`ExprError::Limit`, `max_eval_depth = 512`) de `#CICLO` real.
- **Impresión dispersa y acotada (`spreadsheet.h`, `visualization.h`)**: `visual::print_table` eliminó la matriz densa `std::vector<std::string> grid(cols * rows)` y valida `visual::check_table_bounds(cols, rows)` contra `visual::max_table_cells` (`100'000`) antes de iterar, evitando agotamiento de memoria (p. ej. `XFD1048576`) y desbordamientos de `int` en `INT_MAX` (también en los bucles de `expand()`).

### 14.4 Concurrencia e higiene de cabeceras (`spreadsheet.h`, `exprtree.h`, `traversalops.h`, `traits.h`)
- **Eliminación de estado mutable compartido y snapshot en `TableView` (`spreadsheet.h`, `traversalops.h`, `visualization.h`)**: se eliminó `mutable m_active` de `Sheet` pasando `ActiveSet&` por evaluación. `Sheet::table_view()` construye bajo `m_mutex` un snapshot disperso autocontenido (solo ampliando `m_cols`/`m_rows` para celdas no vacías), `Sheet::print_table()` toma un único snapshot y valida sus dimensiones, y `VisualOp::print_table` delega sin doble bloqueo.
- **Copia y movimiento seguros (`spreadsheet.h`, `exprtree.h`)**: `Sheet` define copia/movimiento bloqueando `m_mutex`; `ExprTree` clona bajo un único `lock_guard` en su constructor de copia y retira `noexcept` de movimiento/`swap`.
- **Higiene (`exprtree.h`, `spreadsheet.h`, `traits.h`)**: reemplazados los include guards reservados (`CONTAINERS_EXPRTREE_H`, `CONTAINERS_SPREADSHEET_H`), añadidos `#include "hashtable.h"` y `"visualization.h"` en `spreadsheet.h`, y actualizada la documentación de `SheetTraits::SequenceType` en `traits.h`.

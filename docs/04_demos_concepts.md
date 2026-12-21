# Los demos: reutilización con plantillas y *concepts* (`Demos.cpp`)

Este documento explica cómo `Demos.cpp` prueba **9 contenedores distintos** (Vector, 4 listas, 2 heaps, BST y AVL, más las versiones descendentes de las listas y los árboles), además dla `HashTable`, con **un solo conjunto de funciones de prueba**. La clave son las plantillas y los *concepts* de C++20: cada prueba se activa o se omite según lo que el contenedor **sabe hacer**, sin un solo `if (tipo == ...)`.

---

## 1. Punto de entrada

`main.cpp` tiene una tabla con el nombre de cada demo y la función que lo ejecuta:

```cpp
// Compilar asi: make
// Ejecutar asi: ./main avl hash   (sin argumentos corre todos)
int main(int argc, char* argv[]) {
    const std::map<std::string_view, void (*)()> demos{
        {"vector", DemoVector},
        {"race", DemoRaceCondition},
        {"list", DemoLinkedList},
        {"circular", DemoCircularLinkedList},
        {"double", DemoDoubleLinkedList},
        {"circular-double", DemoCircularDoubleLinkedList},
        {"heap", DemoHeap},
        {"bst", DemoBinaryTree},
        {"avl", DemoAVL},
        {"hash", DemoHashTable},
        {"avl-steps", DemoAVLStepByStep},
        {"hash-steps", DemoHashTableStepByStep},
        {"merkle-base", DemoMerkleTree},
        {"merkle-bitcoin", DemoMerkleBitcoin},
        {"merkle-steps", DemoMerkleTreeStepByStep},
    };

    if (argc == 1) {
        for (const auto& [name, demo] : demos)
            demo();
        return 0;
    }

    for (int i = 1; i < argc; ++i) {
        auto it = demos.find(argv[i]);
        if (it == demos.end()) {
            std::cerr << "Demo desconocido: " << argv[i] << "\nDisponibles:";
            for (const auto& [name, demo] : demos)
                std::cerr << ' ' << name;
            std::cerr << '\n';
            return 1;
        }
        it->second();
    }
    return 0;
}
```

- **Sin argumentos** (`./main`) corre todos los demos, en el orden alfabético del `std::map`.
- **Con argumentos** (`./main avl hash`) corre solo esos, en el orden dado. Un nombre desconocido muestra la lista de los disponibles y termina con código 1.
- La tabla guarda **punteros a función** (`void (*)()`): todas las funciones `DemoXxx` tienen la misma firma, así que caben en el mismo `map`.

`Demos.h` solo declara las funciones `DemoXxx()`. Casi todas son una línea que llama a la plantilla genérica `Demo` con el tipo correspondiente:

```cpp
void DemoLinkedList() { Demo<SortedLinkedList<TX>, SortedLinkedList<TX, std::greater<TX>>>("LinkedList"); }
void DemoCircularLinkedList() {
    Demo<SortedCircularLinkedList<TX>, SortedCircularLinkedList<TX, std::greater<TX>>>("CircularLinkedList");
}
void DemoDoubleLinkedList() {
    Demo<SortedDoubleLinkedList<TX>, SortedDoubleLinkedList<TX, std::greater<TX>>>("DoubleLinkedList");
}
void DemoCircularDoubleLinkedList() {
    Demo<SortedCircularDoubleLinkedList<TX>, SortedCircularDoubleLinkedList<TX, std::greater<TX>>>(
        "CircularDoubleLinkedList");
}
void DemoHeap() {
    Demo<MinHeap<int>>("MinHeap");
    Demo<MaxHeap<int>>("MaxHeap");
}
void DemoBinaryTree() { Demo<BinarySearchTree<TX>, BinarySearchTree<TX, std::greater<TX>>>("BinaryTree"); }
void DemoAVL() {
    Demo<AVLSearchTree<TX>, AVLSearchTree<TX, std::greater<TX>>>("AVL");
    DemoRaceCondition<AVLSearchTree<TX>>("AVL");
}
```

Los alias vienen de `containers/aliases.h`. La versión descendente de cada contenedor **no es otro tipo de contenedor**: es el mismo alias con `std::greater<TX>` como comparador.

```cpp
template <typename T>
using VectorOf = Vector<VectorTraits<T>>;

template <typename T, typename Compare = std::less<T>>
using SortedLinkedList = LinkedList<LinkedListTraits<T, Compare>>;
// SortedCircularLinkedList, SortedDoubleLinkedList, SortedCircularDoubleLinkedList: igual

template <typename T, typename Compare = std::less<T>>
using BinarySearchTree = BinaryTree<BinaryTreeTraits<T, Compare>>;

template <typename T, typename Compare = std::less<T>>
using AVLSearchTree = AVLTree<AVLTraits<T, Compare>>;

template <typename T> using MinHeap = Heap<HeapTraits<T, std::less<T>>>;
template <typename T> using MaxHeap = Heap<HeapTraits<T, std::greater<T>>>;
```

**No existe un `TestLinkedList` ni un `TestAVL`.** Todo pasa por `Demo<C>`. Las excepciones son `DemoVector` (que además prueba un `VectorOf<std::string>` y los recorridos `const`), `DemoHashTable`, `DemoMerkleTree` y los tres demos "paso a paso" (§9).

---

## 2. ¿Qué es un *concept*?

Un concept es un **predicado sobre tipos que se evalúa al compilar**. La forma más común usa `requires`, que lista expresiones que tienen que compilar:

```cpp
template <typename C>
concept HeapLike = requires(C& c) {
    c.top();
    c.pop();
};
```

"`C` es `HeapLike` si, dado un `C& c`, las expresiones `c.top()` y `c.pop()` son válidas." No se ejecuta nada: el compilador solo verifica que tengan sentido. Esto se llama *duck typing* en tiempo de compilación: "si tiene `top` y `pop`, es un heap".

En este proyecto los concepts se usan de **dos maneras** distintas:

| Uso | Sintaxis | Si el tipo no cumple |
|---|---|---|
| **Restricción** | `template <TreeLike Tree> void f(...)` o `requires X<T>` | error de compilación claro ("constraint not satisfied") |
| **Pregunta** | `if constexpr (TreeLike<C>) { ... }` | se salta la rama: **ni se compila** para ese tipo |

La segunda forma es la que permite tener **una sola función de prueba** para todos los contenedores. Dentro de una plantilla, la rama descartada por `if constexpr` no se instancia. Por eso dentro de `if constexpr (HeapLike<C>)` se puede escribir `container.pop()` aunque un `Vector` no tenga `pop`.

Incluso se puede preguntar sin declarar un concept con nombre, con un `requires` suelto. `TestTraversal` lo hace para saber si existe `rcall`:

```cpp
if constexpr (requires { container.rcall(PrintNode<Node>, std::cout); }) { ... }
```

---

## 3. Los concepts de `Demos.cpp`

```cpp
template <typename C>
concept Insertable = requires(C& c, const typename C::value_type& v, Ref r) { c.insert(v, r); };

template <typename C>
concept HeapLike = requires(C& c) {
    c.top();
    c.pop();
};

template <typename C>
concept TreeLike = requires(C& t, const typename C::value_type& v, std::ostream& os) {
    t.InOrder();
    t.PreOrder();
    t.PostOrder();
    t.height();
    t.remove(v);
    t.print_tree(os, visual::Layout::Sideways);
};

template <typename C>
concept Mutable = requires(C& c) { c.ApplyFunction([](auto&) {}); };

template <typename C>
concept Circular = visual::CircularView<C>;

template <typename C>
concept Copyable = std::is_copy_constructible_v<C> && std::is_copy_assignable_v<C>;
```

| Concept | Pregunta | Para qué prueba se usa |
|---|---|---|
| `Insertable` | ¿tiene `insert(valor, ref)` (inserción ordenada)? | pruebas de `insert` y de copia, y la versión descendente |
| `HeapLike` | ¿tiene `top()` y `pop()`? | mostrar el orden de extracción |
| `TreeLike` | ¿tiene los 3 recorridos, `height`, `remove` y `print_tree` con un `Layout`? | todas las pruebas de árbol |
| `Mutable` | ¿tiene `ApplyFunction`? Es decir, ¿se pueden modificar sus valores? | `AddOne`, `AddX` |
| `Circular` | ¿es una lista circular? | imprimir el ciclo |
| `Copyable` | ¿se puede copiar y asignar? | `TestCopyAndClear` |

### 3.1 `Circular`: un concept construido sobre otro

```cpp
// visualization.h
template <class C>
concept LinkedView = LinearView<C> && requires(const typename C::Node& node) { node.m_pNext; };

template <class C>
concept CircularView = LinkedView<C> && C::is_circular;

// linkedlist.h
template <typename Traits, bool Double = false, bool Circular = false, typename Ops = FullTraversalOps>
class LinkedList : public Ops {
public:
    static constexpr bool is_circular = Circular;
    ...
};

// Demos.cpp
template <typename C>
concept Circular = visual::CircularView<C>;
```

- `LinkedList` **publica** si es circular con una constante `static constexpr bool is_circular`, copiada de su parámetro de plantilla.
- `visual::CircularView` primero exige que sea una lista (`LinkedView`: sus nodos tienen `m_pNext`) y solo después lee `C::is_circular`. El orden importa: un `Vector` no tiene `is_circular`, pero como no cumple `LinkedView`, la conjunción se corta antes y el concept vale `false` en lugar de dar error.
- `Demos.cpp` no repite la lógica: reutiliza el concept que ya existía para el dibujo. Funciona tanto para la circular simple como para la doble, con cualquier conjunto de mixins `Ops`.

### 3.2 `Copyable`: un concept a partir de *type traits*

`Copyable` no usa `requires`. Combina dos `type_traits` de la biblioteca estándar. Un concept puede ser **cualquier expresión booleana constante**.

¿Por qué hace falta? Todos los contenedores heredan un `std::mutex` a través de `LockableOp`, y `std::mutex` no se puede copiar. `LockableOp` lo resuelve definiendo una copia que **no copia el mutex** (cada objeto tiene el suyo):

```cpp
class LockableOp {
protected:
    mutable std::mutex m_mutex;
public:
    LockableOp() = default;
    LockableOp(const LockableOp&) noexcept {}
    LockableOp& operator=(const LockableOp&) noexcept { return *this; }
};
```

Además, `Vector`, `LinkedList`, `Heap` y `BinaryTree` definen su propia copia profunda, así que hoy todos son `Copyable`. El concept protege la prueba para cualquier contenedor nuevo que no lo sea.

### 3.3 Concepts que vienen de la biblioteca del proyecto

| Concept | Archivo | Uso en los demos |
|---|---|---|
| `ReverseTraversable` | `traversalops.h` | ¿tiene `rbegin()`/`rend()`? → ciclo hacia atrás en `PrintCycles` |
| `visual::HasTreeView` | `visualization.h` | ¿se puede dibujar como árbol? |
| `visual::CircularView` | `visualization.h` | base de `Circular` |
| `PrintableContainer` / `ReadableContainer` | `container_stream.h` | son los que habilitan `<<` y `>>`, que los demos usan siempre |

---

## 4. Qué cumple cada contenedor

| Contenedor | Insertable | Mutable | Circular | TreeLike | HeapLike | Copyable | ReverseTraversable | HasTreeView |
|---|:-:|:-:|:-:|:-:|:-:|:-:|:-:|:-:|
| `VectorOf` | | ✓ | | | | ✓ | ✓ | |
| `SortedLinkedList` | ✓ | ✓ | | | | ✓ | | |
| `SortedCircularLinkedList` | ✓ | ✓ | ✓ | | | ✓ | | |
| `SortedDoubleLinkedList` | ✓ | ✓ | | | | ✓ | ✓ | |
| `SortedCircularDoubleLinkedList` | ✓ | ✓ | ✓ | | | ✓ | ✓ | |
| `MinHeap` / `MaxHeap` | | | | | ✓ | ✓ | ✓ | ✓ |
| `BinarySearchTree` / `AVLSearchTree` | ✓ | | | ✓ | | ✓ | ✓ | ✓ |

Algunas razones:
- **El Vector no es `Insertable`:** solo tiene `push_back` (al final), no `insert` ordenado.
- **Los árboles y el Heap no son `Mutable`:** heredan `SearchTraversalOps`, que **no incluye** `ApplyFunctionOp`. Si se cambiaran sus valores en el lugar, se rompería el orden del BST o la propiedad del heap. Lo impide el sistema de tipos.
- **Las listas simples no son `ReverseTraversable`:** `rbegin()` está declarado con `requires Double`, así que solo existe en las dobles.
- **El Heap es `HasTreeView` pero no `TreeLike`:** se puede dibujar como árbol, pero no tiene recorridos ni `remove`.

---

## 5. La función `Demo`: el "orquestador"

```cpp
template <typename Desc = void, typename C> void Demo(C& container, const std::string& name) {
    PrintColor("Demo" + name);
    TestStructure(container, name);

    if constexpr (Circular<C>)
        PrintCycles(container, "");

    if constexpr (Mutable<C> && Insertable<C>)
        TestApplyFunction(container);

    if constexpr (!std::is_void_v<Desc>)
        TestDescending<Desc>(name + " descendente");

    if constexpr (TreeLike<C>)
        TestTree<C>(name);

    if constexpr (Mutable<C> && Insertable<C>)
        DemoRaceCondition<C>(name);
}

template <typename C, typename Desc = void> void Demo(const std::string& name) {
    C container;
    Demo<Desc>(container, name);
}
```

- **Dos sobrecargas:** una recibe un contenedor ya creado (`Demo(vec, "Vector")`) y la otra lo crea ella misma (`Demo<AVLSearchTree<TX>>("AVL")`).
- **`template <typename Desc = void, typename C>`:** `Desc` va primero con un valor por defecto, y `C` va después sin valor por defecto. Esto es válido porque `C` se **deduce** del argumento `container`. Así se puede escribir `Demo<SortedLinkedList<TX, std::greater<TX>>>(lista, "...")` indicando solo `Desc`.
- **`Desc = void` como "opcional":** la versión descendente se pasa para las listas y los árboles (`BinarySearchTree<TX, std::greater<TX>>`, `AVLSearchTree<TX, std::greater<TX>>`). Para los árboles, `TestDescending` también la dibuja con `print_tree`. Si no se pasa, vale `void`, y `if constexpr (!std::is_void_v<Desc>)` saca esa prueba.
- **Cada `if constexpr` es un "¿este contenedor sabe hacer esto?"**. Para el AVL solo se compilan `TestStructure`, `TestDescending` y `TestTree`; para una lista circular, `TestStructure`, `PrintCycles`, `TestApplyFunction`, `TestDescending` y `DemoRaceCondition`.

### Qué ejecuta cada contenedor

| Prueba | Vector | Listas | Listas circulares | Heaps | BST / AVL |
|---|:-:|:-:|:-:|:-:|:-:|
| `TestStructure` | ✓ | ✓ | ✓ | ✓ | ✓ |
| `PrintCycles` | | | ✓ | | |
| `TestApplyFunction` | | ✓ | ✓ | | |
| `TestDescending` | | ✓ | ✓ | | ✓ |
| `TestTree` | | | | | ✓ |
| `DemoRaceCondition` (200 000 elementos) | aparte¹ | ✓ | ✓ | | aparte² |

¹ `DemoRaceCondition()` (el demo `race`) llama a `DemoRaceCondition<VectorOf<TX>>` directamente, porque el Vector no es `Insertable`.
² Los árboles no son `Mutable`, así que `Demo` no lo ejecuta para ellos. `DemoAVL()` lo llama explícitamente; `DemoBinaryTree()` no.

---

## 6. `TestStructure`: la prueba común a todos

```cpp
template <typename Container>
void TestStructure(Container& container, const std::string& name) {
    PrintColor(name);
    const Values<Container> values{{5, 50}, {1, 10}, {4, 40}, {2, 20}, {7, 70}, {5, 51}};

    TestContainer(container, values, name + ".txt");
    TestTraversal(container, name);
    TestVisualize(container, name);

    if constexpr (HeapLike<Container>) { /* top() y pop() hasta vaciarlo */ }

    container.clear();
    TestGenericContainer(container, name + "_persist.txt");
    TestInvalidRead(container, name);

    if constexpr (Copyable<Container>) {
        Container copyAndClear;
        TestCopyAndClear(copyAndClear, name);
    }

    TestRaceCondition<Container>(name, values);
}
```

```cpp
template <typename Container>
using Values = std::vector<std::pair<typename Container::value_type, Ref>>;
```

`Values<C>` es el tipo de "lista de datos de prueba" para cualquier contenedor: pares `(valor, ref)` del `value_type` de ese contenedor.

| Subprueba | Qué verifica | Concepts que consulta |
|---|---|---|
| `TestContainer` | carga los valores con `fill_from` (`push_back` de cada par), los guarda en archivo y los imprime con `<<` | — |
| `TestTraversal` | `call`, el `for` con iteradores, `FirstThat` y, si existe `rcall`, el recorrido inverso | `requires { container.rcall(...) }` |
| `TestVisualize` | `visualize(cout)`. Si dibuja como árbol pero no es árbol (Heap), también como arreglo | `visual::HasTreeView`, `TreeLike` |
| `TestGenericContainer` | `empty`, `push_back`, `insert`, copia, asignación, guardar/leer y `clear` + reutilización | `Insertable` |
| `TestInvalidRead` | leer `"[(7,70),broken]"` **debe fallar** y **no debe modificar** el contenedor | — |
| `TestCopyAndClear` | `clear` doble, autoasignación `c = c`, copia independiente y reutilización | `Insertable` |
| `TestRaceCondition` | 5 hilos hacen `push_back` al mismo tiempo; no se debe perder ningún elemento (verifica el mutex) | — |

Todas estas funciones solo usan la interfaz común (`push_back`, `clear`, `empty`, `begin`/`end`, `<<`, `>>`, `call`, `FirstThat`, `visualize`), que todos los contenedores tienen gracias a los mixins de `traversalops.h`.

---

## 7. Funciones auxiliares genéricas

| Función | Qué hace | Detalle interesante |
|---|---|---|
| `PrintColor(value, color)` | imprime con color ANSI | Usa `visual::Painter` y `visual::to_text`: solo colorea si la salida es una terminal y no está definida `NO_COLOR`. Así no se ensucian los archivos. |
| `WithDemoFile(nombre, f)` | ejecuta `f` y después **borra el archivo**, aunque `f` lance una excepción | `catch (...) { borrar; throw; }`: limpieza garantizada |
| `SaveTo` / `LoadFrom` | `file << c` / `file >> c` con verificación de errores | funcionan con cualquier contenedor que tenga `<<`/`>>` |
| `fill_from` (de `traversalops.h`) | hace `push_back` de todos los pares | si algo lanza una excepción, deja el contenedor vacío. Lo usan también los constructores con `initializer_list`. |
| `InsertAll` | hace `insert` de todos los `Values<C>` | solo para contenedores `Insertable` |
| `Range` + `ReverseRange(c)` | convierten `rbegin()`/`rend()` en algo usable con un `for` de rango | `Range{a, b}` usa CTAD (deducción de los argumentos de plantilla de la clase) |
| `PrintBracketed(label, body)` | imprime `label: [ ... ]` alrededor de lo que haga `body` | recibe una lambda |
| `PrintTraversal(label, rango)` | imprime cualquier rango | sirve para contenedores, `InOrder()`, `ReverseRange`... |
| `CollectRefs` + `CheckReverse` | verifica que el recorrido inverso sea **exactamente** el directo dado vuelta, comparando las `Ref` | se usa en los 3 pares de recorridos del árbol y en el Vector |
| `PrintCircularTraversal(begin, end)` | imprime `a -> b -> c -> (vuelve a a)` | lo usa `PrintCycles` hacia adelante y hacia atrás |
| `AddOne`, `AddX<T>`, `Square` | funciones que modifican un `GeneralNode<T>&` | se pasan a `ApplyFunction`; `AddX` recibe un argumento extra (`ApplyFunction(AddX<TX>, TX(10))`) |
| `PrintNode<Node>` | imprime un nodo en un stream | se pasa a `call` / `rcall` / `for_each` |
| `KeyText(value)` | texto corto de un valor: su `key()` si la tiene, si no el valor completo | `if constexpr (requires { value.key(); })`; lo usan los demos paso a paso para que la `HashTable` muestre solo la clave |

---

## 8. Restricciones como garantía: pruebas que *exigen* un concept

Algunas funciones no preguntan, **exigen**:

```cpp
template <Circular List>     void PrintCycles(const List& list, const std::string& label);
template <Mutable Container> void TestApplyFunction(Container& container);
template <Insertable Desc>   void TestDescending(const std::string& label);
template <TreeLike Tree>     void CheckTree(const Tree& tree, const std::string& name);
template <TreeLike Tree>     void TestTreeTraversals(const Tree& tree, const std::string& name);
template <TreeLike Tree>     void TestTreeRemove(Tree& tree, const std::string& name);
template <TreeLike Tree>     void TestTreeHeight(const std::string& name);
template <TreeLike Tree>     void TestTree(const std::string& name);
```

Por ejemplo, si alguien llamara a `TestTree<VectorOf<int>>`, el compilador diría que `VectorOf<int>` no cumple `TreeLike`, en lugar de mostrar 200 líneas de error de plantillas sobre un `InOrder` inexistente. Además, la firma **documenta** qué se espera del tipo.

Dentro de esas funciones se combinan las dos formas. Por ejemplo, `PrintCycles` exige `Circular` y además pregunta:

```cpp
template <Circular List> void PrintCycles(const List& list, const std::string& label) {
    if constexpr (ReverseTraversable<List>) {
        // ciclo hacia adelante y hacia atrás (circular doble)
    } else {
        // solo hacia adelante (circular simple)
    }
}
```

Y `TestDescending` exige `Insertable`, pero pregunta `Circular<Desc>` (para imprimir el ciclo) y `TreeLike<Desc>` (para dibujarlo).

### Las pruebas de árbol

| Función | Qué hace |
|---|---|
| `TestTree` | arma el árbol 50/30/70/20/40/60/80/35/65 con su constructor de `initializer_list`, lo dibuja con los 3 estilos de `print_tree` (`Sideways`, vertical, `Cursor`) y llama a las 3 siguientes |
| `TestTreeTraversals` | imprime los 6 recorridos, prueba `traversal_detail::for_each` y verifica con `CheckReverse` que cada recorrido inverso sea el directo dado vuelta |
| `TestTreeRemove` | borra 20 (hoja), 60 (un hijo), 50 (raíz con dos hijos) y 99 (no existe). Después de cada borrado comprueba con `contains` que ya no esté, y `CheckTree` verifica que el inorden siga ordenado y que coincida con `size()`. Lo dibuja con `Layout::Sideways` y prueba la persistencia. |
| `TestTreeHeight` | inserta 1..15 **en orden**, muestra la altura y lo dibuja con los 3 estilos: 15 en el BST (degenerado), 4 en el AVL (balanceado) |

**El mismo código prueba el BST y el AVL.** La diferencia (altura 15 contra 4, y los `[balance]` en el dibujo) sale sola, porque los dos cumplen `TreeLike` y el AVL solo sobrescribe hooks.

---

## 9. Los demos escritos a mano

### 9.1 `DemoHashTable`

La `HashTable` **contiene** un AVL (`HashTable::Tree`) en vez de heredarlo, así que no pasa por `Demo<C>` (no cumple `TreeLike`: no expone `InOrder`, `height`, etc.). El demo hace dos cosas:

**1. Pruebas propias de la tabla**, que usan `operator[]` por clave y claves `std::string`. Se verifican con `Check(ok, "HashTable", mensaje)`, la misma función genérica que usa `CheckMerkle`:

| Paso | Qué prueba |
|---|---|
| `operator[]` | insertar, sobrescribir, `+=`, y que leer una clave que no existe la **crea** con `Value{}` |
| `find` / `contains` / `remove` | modificar por el puntero de `find`, borrar por clave, `contains` con una clave que está y otra que no |
| `>>` y `<<` | leer texto desordenado (reemplaza la tabla) y que al escribirlo salga ordenado por clave |
| `TestInvalidRead` | la misma prueba genérica de lectura inválida de los demás contenedores |

```cpp
std::stringstream stream("[(zoe,40),(beto,18),(ana,22)]");
stream >> edades;
std::cout << edades;       // [(ana,22),(beto,18),(zoe,40)]
```

**2. Reutiliza los tests de árbol sobre el árbol interno**, en una sola línea:

```cpp
TestTree<HashTable<TX, Ref>::Tree>("HashTable (AVL interno)");
```

`HashTable::Tree` es un `AVLTree` normal, así que `TestTree` le hace la visualización, los 6 recorridos, `remove` con `CheckTree`, persistencia y la altura con 1..15. Lo que ya prueba la batería genérica no se repite en el demo de la tabla.

### 9.2 `DemoAVLStepByStep` y `DemoHashTableStepByStep`

Muestran, paso a paso, **cómo quedaría** el árbol sin rebalancear, qué nodo se desbalanceó, qué caso es (LL, RR, LR, RL) y cómo queda después de las rotaciones (ver ejemplos en `02_avl_binarytree_iteradores.md` §4.9 y `03_hashtable.md` §5.1).

La pieza central es la clase `Unbalanced<Tree>`: un **BST normal** con el mismo `value_type` y el mismo `Compare` que el árbol que se quiere mostrar.

```cpp
template <typename Tree>
class Unbalanced : public BinaryTree<BinaryTreeTraits<typename Tree::value_type, typename Tree::Compare>> {
    mutable const Node* m_mark = nullptr;

    int balance(const Node* n) const;                              // altura(der) − altura(izq)
    NodePtr replacement(NodePtr node) const override;              // mismo criterio que el AVL
    void print_node(std::ostream& os, const Node& node) const override;  // "clave[+1]" y <...> si está marcado

public:
    explicit Unbalanced(const Tree& tree);                         // copia el árbol en PREorden
    const Node* unbalanced() const;                                // primer nodo con |balance| > 1, en postorden
    std::string describe(const Node* x) const;                     // "Caso RL: rotacion doble -> ..."
    void print(std::ostream& os, const Node* mark = nullptr) const;
};
```

- **Copiar en preorden** reproduce exactamente la misma forma: cada nodo se inserta después de su padre, así que cae en el mismo lugar.
- **Hooks reutilizados:** sobrescribe `print_node` (de `BinaryTreeBase`) para cambiar la etiqueta y `replacement` para que, al borrar, elija el mismo reemplazo que el AVL. Si no, el "antes" y el "después" no serían comparables.
- **El balance se calcula con alturas** (`this->height(...)`), porque el BST no guarda `m_balance`.
- **`unbalanced()` recorre en postorden:** así encuentra el nodo desbalanceado **más bajo**, que es el que el AVL rota.
- **`describe`** decide el caso con los signos: si el hijo del lado pesado está inclinado al lado contrario (`balance(c) * bf < 0`), es una rotación doble.

`AVLStep` junta todo:

```cpp
template <typename Tree, typename Change>
void AVLStep(Tree& tree, const std::string& title, Change change) {
    Unbalanced<Tree> sketch(tree);        // copia del estado actual
    change(tree, sketch);                 // aplica el mismo cambio a los dos
    PrintColor(title, "1;33");
    if (auto x = sketch.unbalanced()) {   // ¿el BST quedó desbalanceado?
        std::cout << "Como quedaria sin balancear:\n";
        sketch.print(std::cout, x);
        PrintColor(sketch.describe(x), "1;31");
        std::cout << "Luego de rebalancear:\n";
    }
    Unbalanced<Tree>(tree).print(std::cout);   // el AVL real, con la misma etiqueta
    std::cout << '\n';
}
```

El cambio se pasa como una lambda genérica que recibe los dos árboles, por ejemplo `[v](auto& t, auto& s) { s.insert(v, v * 10); t.insert(v, v * 10); }`. En la `HashTable`, el "sketch" usa `s.insert_unique(key, 0)` y el árbol real usa `t[key] = age`. **El mismo `AVLStep` sirve para un `AVLSearchTree<int>` y para una `HashTable`**, porque `Unbalanced` solo pide `value_type`, `Compare`, `ref_type` y `PreOrder()`, y la tabla los expone.

### 9.3 `DemoMerkleTree` y `DemoMerkleTreeStepByStep`

`MerkleTree` hereda de `BinaryTreeBase` (no de `BinaryTree`), así que cumple `SixOrderTree` pero no `TreeLike` (no tiene `remove`). El demo reutiliza lo que sí aplica y agrega pruebas propias. Todo el apoyo son **funciones sueltas**, no clases:

| Función | Qué hace |
|---|---|
| `TestTraversal`, `TestTreeTraversals` | Las mismas genéricas de los demás contenedores (`SixOrderTree`) |
| `ShortHash(digest)` | Los 4 últimos dígitos hex del hash, para que la salida sea legible |
| `Check(ok, nombre, mensaje)` / `CheckMerkle` | Verificador genérico que lanza `runtime_error` |
| `TestMerkleProofs` | Cada hoja: la prueba verifica; un bloque o una raíz alterados no |
| `TestMerkleUpdate` | `update` cambia la raíz, coincide con reconstruir, es reversible y la copia es independiente |
| `TestMerkleCopyAndClear` | Árbol vacío, copia, `clear` doble y árbol de una hoja |
| `TestMerkleRace` | 5 hilos con `update`/`proof`/`root_hash`; la raíz final debe ser consistente |

`DemoMerkleTreeStepByStep` (`./main merkle-steps`) muestra el árbol de `A..E` con `ShowMerkle`, hace un `update(2, "C2")` y recalcula a mano `h0 = H(D)`, `h1 = H(...)`, ... hasta la raíz usando `proof(3)` y `StdMerkleHasher`. `ShowMerkle` llama a `PrintMerkleNode`, una recursión de 5 líneas (hijo derecho, nodo, hijo izquierdo) que imprime `bloque:hash` en las hojas y solo el hash en los internos. No se usa `print_tree` porque ese imprime el hash completo de 64 bits en cada nodo.

---

## 10. Resumen: por qué funciona la reutilización

```
              ┌────────────────────────────────────────┐
              │  Interfaz común (mixins traversalops)  │
              │  push_back · clear · empty · begin/end │
              │  << · >> · call · FirstThat · visualize│
              └──────────────────┬─────────────────────┘
                                 │  todos los contenedores la tienen
                                 ▼
   TestStructure / TestContainer / TestTraversal / ...   ← se escriben UNA vez
                                 │
              ┌──────────────────┴─────────────────────┐
              │  if constexpr (Concept<C>)             │
              │  activa lo que es propio de cada tipo  │
              └────────────────────────────────────────┘
     Insertable → insert │ HeapLike → pop │ TreeLike → recorridos
     Mutable → ApplyFunction │ Circular → ciclos │ Copyable → copia
```

1. **Una interfaz común:** gracias a los mixins, todos los contenedores responden a las mismas operaciones básicas.
2. **Plantillas:** cada prueba se escribe una vez para un `Container` cualquiera.
3. **Concepts como preguntas (`if constexpr`):** activan las pruebas específicas solo donde tienen sentido, y la rama descartada ni se compila.
4. **Concepts como restricciones:** las funciones específicas declaran qué necesitan y fallan con un mensaje claro si se usan mal.

Para agregar un contenedor nuevo a los demos bastan dos líneas: `void DemoNuevo() { Demo<Nuevo<TX>>("Nuevo"); }` en `Demos.cpp` (y su declaración en `Demos.h`), y `{"nuevo", DemoNuevo}` en la tabla de `main.cpp`. Recibirá automáticamente todas las pruebas que correspondan a lo que sabe hacer.

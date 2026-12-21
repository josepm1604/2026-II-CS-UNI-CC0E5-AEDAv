# Lectura y escritura de archivos en los contenedores

Código: `FileOp` en `containers/core/traversalops.h`. Está incluido en todos los conjuntos de mixins (`ForwardTraversalOps`, `FullTraversalOps`, `SearchTraversalOps`, `ForwardSearchTraversalOps`, `ExprTraversalOps`, `MerkleTraversalOps`, `SheetTraversalOps`, `SerializableTraversalOps`), así que lo tienen `Vector`, las cuatro listas, `Heap`, `BinaryTree`, `AVLTree`, `BTree`, `BPlusTree`, `ExprTree`, `MerkleTree`, `Sheet`, `Graph` y `RTree`. Demo: `./main files`.

`HashTable` no usa estos mixins: tiene su propio `operator<<`/`>>`.

## 1. Formato de texto completo: `save` / `load`

```cpp
tree.save("datos.txt");     // [(valor,ref),(valor,ref),...]
tree.load("datos.txt");
```

Es el mismo formato de `operator<<` y `operator>>`. Para `Graph`, `RTree` y `Sheet` se usa su `write_stream`/`read_stream`. `load` reemplaza el contenido; si el archivo no existe o el texto es inválido lanza `std::runtime_error` y el contenedor **no cambia**.

## 2. Registros con identificador: `save_records` / `load_records`

Una línea por elemento: `id valor`, donde el **id es la referencia (`ref`) del nodo**.

```
# comentario: las líneas vacías y las que empiezan con # se ignoran
101 hola mundo
102 segunda linea
103 otro texto
```

```cpp
VectorOf<std::string> palabras;
std::size_t n = palabras.load_records("palabras.txt");   // 3
palabras.save_records("salida.txt");
```

Reglas:

- El id se lee con `operator>>` del tipo de la referencia (`Ref` por defecto).
- Si el valor es `std::string`, es **el resto de la línea** sin los espacios iniciales: puede tener espacios, comas o paréntesis; un valor vacío es válido. No puede contener saltos de línea ni empezar con espacios.
- Para los demás tipos, el valor se lee con `operator>>`.
- Se aceptan finales de línea de Windows (`\r\n`).
- Devuelve la cantidad de registros leídos. Se leen primero a un contenedor temporal: si alguna línea es inválida lanza `std::runtime_error("archivo:línea: registro invalido")` y el contenedor **no cambia**.
- Un archivo así se puede escribir a mano o exportar desde una hoja de cálculo.

## 3. Requisitos de cada método

| Método | Requiere |
|---|---|
| `save` | contenedor imprimible (`PrintableContainer`) o con `write_stream` |
| `load` | contenedor legible (`ReadableContainer`) o con `read_stream` |
| `save_records` | `PrintableContainer` (recorrer nodos `(valor, ref)`) |
| `load_records` | `ReadableContainer` (`clear()` y `push_back(valor, ref)`) |

Los contenedores que no cumplen un requisito simplemente no tienen ese método (por ejemplo, `ExprTree` y `MerkleTree` no tienen `load`).

## 4. Qué se prueba

`DemoFiles` guarda y lee diez tipos de contenedor por los dos formatos y compara su contenido (ordenado, porque las listas ordenadas y los heaps pueden reordenar los elementos); lee un archivo escrito a mano con comentarios, líneas vacías y `\r\n`; y comprueba que los registros inválidos (id no numérico, falta el valor, falta el archivo) lanzan la excepción y dejan el contenedor igual.

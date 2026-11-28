using System.Windows;
using System.Windows.Controls;
using System.Windows.Input;

namespace NotchDeck.Widgets;

public partial class ShelfView : UserControl
{
    private Point _pressPoint;

    public ShelfView() => InitializeComponent();

    private void Item_MouseDown(object sender, MouseButtonEventArgs e)
    {
        _pressPoint = e.GetPosition(this);
        if (e.ClickCount == 2 && sender is FrameworkElement { DataContext: ShelfItem item } &&
            DataContext is Island.IslandViewModel vm)
        {
            vm.Shelf.RevealCommand.Execute(item);
            e.Handled = true;
        }
    }

    private void Item_MouseMove(object sender, MouseEventArgs e)
    {
        if (e.LeftButton != MouseButtonState.Pressed) return;
        if (sender is not FrameworkElement { DataContext: ShelfItem item } element) return;

        var delta = e.GetPosition(this) - _pressPoint;
        if (System.Math.Abs(delta.X) < SystemParameters.MinimumHorizontalDragDistance &&
            System.Math.Abs(delta.Y) < SystemParameters.MinimumVerticalDragDistance)
            return;

        var data = new DataObject(DataFormats.FileDrop, new[] { item.Path });
        DragDrop.DoDragDrop(element, data, DragDropEffects.Copy | DragDropEffects.Move | DragDropEffects.Link);
    }
}

mod renderer;

use winit::{
    event::{DeviceEvent, ElementState, Event, KeyboardInput, MouseButton,
            VirtualKeyCode, WindowEvent},
    event_loop::{ControlFlow, EventLoop},
    window::{WindowBuilder, CursorGrabMode},
};

fn main() {
    let event_loop = EventLoop::new();
    let window = WindowBuilder::new()
        .with_title("SDF Renderer")
        .with_inner_size(winit::dpi::LogicalSize::new(800u32, 600u32))
        .build(&event_loop)
        .unwrap();

    let mut renderer = pollster::block_on(renderer::Renderer::new(&window));
    let mut mouse_captured = false;

    event_loop.run(move |event, _, control_flow| {
        *control_flow = ControlFlow::Poll;

        match event {
            Event::WindowEvent { event, .. } => match event {
                WindowEvent::CloseRequested => {
                    *control_flow = ControlFlow::Exit;
                }
                WindowEvent::Resized(size) => {
                    renderer.resize(size);
                }

                WindowEvent::MouseInput { state, button, .. } => {
                    if button == MouseButton::Left && state == ElementState::Pressed {
                        if !mouse_captured {
                            if window.set_cursor_grab(CursorGrabMode::Locked).is_err() {
                                window.set_cursor_grab(CursorGrabMode::Confined).ok();
                            }
                            window.set_cursor_visible(false);
                            mouse_captured = true;
                        }
                    }
                }

                WindowEvent::KeyboardInput {
                    input: KeyboardInput { state, virtual_keycode: Some(key), .. }, ..
                } => {
                    let pressed = state == ElementState::Pressed;
                    match key {
                        VirtualKeyCode::Escape => {
                            if pressed {
                                if mouse_captured {
                                    window.set_cursor_grab(CursorGrabMode::None).ok();
                                    window.set_cursor_visible(true);
                                    mouse_captured = false;
                                } else {
                                    *control_flow = ControlFlow::Exit;
                                }
                            }
                        }
                        VirtualKeyCode::W => renderer.input.forward  = pressed,
                        VirtualKeyCode::S => renderer.input.backward = pressed,
                        VirtualKeyCode::A => renderer.input.left     = pressed,
                        VirtualKeyCode::D => renderer.input.right    = pressed,
                        VirtualKeyCode::Q => renderer.input.down     = pressed,
                        VirtualKeyCode::E => renderer.input.up       = pressed,
                        _ => {}
                    }
                }

                _ => {}
            },

            Event::DeviceEvent { event: DeviceEvent::MouseMotion { delta }, .. } => {
                if mouse_captured {
                    renderer.input.mouse_dx += delta.0 as f32;
                    renderer.input.mouse_dy += delta.1 as f32;
                }
            }

            Event::RedrawRequested(_) => {
                renderer.update();
                renderer.render().unwrap();
            }
            Event::MainEventsCleared => {
                window.request_redraw();
            }
            _ => {}
        }
    });
}
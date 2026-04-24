use winit::window::Window;
use winit::dpi::PhysicalSize;
use std::time::Instant;
use bytemuck::{Pod, Zeroable};
use glam::Vec3;

// ─── INPUT STATE ──────────────────────────────────────────

pub struct InputState {
    pub forward:  bool,
    pub backward: bool,
    pub left:     bool,
    pub right:    bool,
    pub up:       bool,
    pub down:     bool,
    pub mouse_dx: f32,
    pub mouse_dy: f32,
}

impl InputState {
    fn new() -> Self {
        Self {
            forward: false, backward: false,
            left: false, right: false,
            up: false, down: false,
            mouse_dx: 0.0, mouse_dy: 0.0,
        }
    }
}

// ─── CAMERA ───────────────────────────────────────────────

struct Camera {
    pos:   Vec3,
    yaw:   f32,  // горизонталь, радианы
    pitch: f32,  // вертикаль, радианы
}

impl Camera {
    fn new() -> Self {
        Self {
            pos:   Vec3::new(0.0, 1.5, 5.0),
            yaw:   std::f32::consts::PI, // смотрим в -Z
            pitch: -0.2,
        }
    }

    fn forward(&self) -> Vec3 {
        Vec3::new(
            self.yaw.sin() * self.pitch.cos(),
            self.pitch.sin(),
            self.yaw.cos() * self.pitch.cos(),
        ).normalize()
    }

    fn right(&self) -> Vec3 {
        self.forward().cross(Vec3::Y).normalize()
    }

    fn update(&mut self, input: &mut InputState, dt: f32) {
        // Мышь — поворот
        let sensitivity = 0.002;
        self.yaw   += input.mouse_dx * sensitivity;
        self.pitch  -= input.mouse_dy * sensitivity;
        self.pitch   = self.pitch.clamp(-1.4, 1.4);
        input.mouse_dx = 0.0;
        input.mouse_dy = 0.0;

        // WASD — движение
        let speed = 4.0;
        let fwd   = self.forward();
        let right = self.right();

        if input.forward  { self.pos += fwd   * speed * dt; }
        if input.backward { self.pos -= fwd   * speed * dt; }
        if input.right    { self.pos += right * speed * dt; }
        if input.left     { self.pos -= right * speed * dt; }
        if input.up       { self.pos += Vec3::Y * speed * dt; }
        if input.down     { self.pos -= Vec3::Y * speed * dt; }
    }
}

// ─── UNIFORMS ─────────────────────────────────────────────

#[repr(C)]
#[derive(Copy, Clone, Pod, Zeroable)]
struct Uniforms {
    // Камера
    cam_pos:     [f32; 3],
    time:        f32,
    cam_forward: [f32; 3],
    width:       f32,
    cam_right:   [f32; 3],
    height:      f32,
    cam_up:      [f32; 3],
    _pad:        f32,
}

// ─── RENDERER ─────────────────────────────────────────────

pub struct Renderer {
    surface:        wgpu::Surface,
    device:         wgpu::Device,
    queue:          wgpu::Queue,
    config:         wgpu::SurfaceConfiguration,
    pipeline:       wgpu::RenderPipeline,
    uniform_buffer: wgpu::Buffer,
    bind_group:     wgpu::BindGroup,
    start:          Instant,
    last_frame:     Instant,
    camera:         Camera,
    pub input:      InputState,
}

impl Renderer {
    pub async fn new(window: &Window) -> Self {
        let size = window.inner_size();

        let instance = wgpu::Instance::new(wgpu::InstanceDescriptor {
            backends: wgpu::Backends::all(),
            dx12_shader_compiler: Default::default(),
        });

        let surface = unsafe { instance.create_surface(window) }.unwrap();

        let adapter = instance
            .request_adapter(&wgpu::RequestAdapterOptions {
                power_preference: wgpu::PowerPreference::HighPerformance,
                compatible_surface: Some(&surface),
                force_fallback_adapter: false,
            })
            .await.unwrap();

        let (device, queue) = adapter
            .request_device(
                &wgpu::DeviceDescriptor {
                    label: None,
                    features: wgpu::Features::empty(),
                    limits: wgpu::Limits::default(),
                },
                None,
            )
            .await.unwrap();

        let surface_caps = surface.get_capabilities(&adapter);
        let format = surface_caps.formats[0];

        let config = wgpu::SurfaceConfiguration {
            usage: wgpu::TextureUsages::RENDER_ATTACHMENT,
            format,
            width: size.width,
            height: size.height,
            present_mode: wgpu::PresentMode::Fifo,
            alpha_mode: surface_caps.alpha_modes[0],
            view_formats: vec![],
        };
        surface.configure(&device, &config);

        let uniform_buffer = device.create_buffer(&wgpu::BufferDescriptor {
            label: Some("uniform buffer"),
            size: std::mem::size_of::<Uniforms>() as u64,
            usage: wgpu::BufferUsages::UNIFORM | wgpu::BufferUsages::COPY_DST,
            mapped_at_creation: false,
        });

        let bind_group_layout = device.create_bind_group_layout(
            &wgpu::BindGroupLayoutDescriptor {
                label: None,
                entries: &[wgpu::BindGroupLayoutEntry {
                    binding: 0,
                    visibility: wgpu::ShaderStages::FRAGMENT,
                    ty: wgpu::BindingType::Buffer {
                        ty: wgpu::BufferBindingType::Uniform,
                        has_dynamic_offset: false,
                        min_binding_size: None,
                    },
                    count: None,
                }],
            }
        );

        let bind_group = device.create_bind_group(&wgpu::BindGroupDescriptor {
            label: None,
            layout: &bind_group_layout,
            entries: &[wgpu::BindGroupEntry {
                binding: 0,
                resource: uniform_buffer.as_entire_binding(),
            }],
        });

        let pipeline = Self::create_pipeline(&device, format, &bind_group_layout);

        Self {
            surface, device, queue, config,
            pipeline, uniform_buffer, bind_group,
            start:      Instant::now(),
            last_frame: Instant::now(),
            camera:     Camera::new(),
            input:      InputState::new(),
        }
    }

    fn create_pipeline(
        device: &wgpu::Device,
        format: wgpu::TextureFormat,
        bgl:    &wgpu::BindGroupLayout,
    ) -> wgpu::RenderPipeline {
        let shader = device.create_shader_module(wgpu::ShaderModuleDescriptor {
            label: Some("shader"),
            source: wgpu::ShaderSource::Wgsl(include_str!("shader.wgsl").into()),
        });
        let layout = device.create_pipeline_layout(&wgpu::PipelineLayoutDescriptor {
            label: None,
            bind_group_layouts: &[bgl],
            push_constant_ranges: &[],
        });
        device.create_render_pipeline(&wgpu::RenderPipelineDescriptor {
            label: None,
            layout: Some(&layout),
            vertex: wgpu::VertexState {
                module: &shader, entry_point: "vs_main", buffers: &[],
            },
            fragment: Some(wgpu::FragmentState {
                module: &shader,
                entry_point: "fs_main",
                targets: &[Some(wgpu::ColorTargetState {
                    format,
                    blend: Some(wgpu::BlendState::REPLACE),
                    write_mask: wgpu::ColorWrites::ALL,
                })],
            }),
            primitive: wgpu::PrimitiveState {
                topology: wgpu::PrimitiveTopology::TriangleList,
                ..Default::default()
            },
            depth_stencil: None,
            multisample: wgpu::MultisampleState::default(),
            multiview: None,
        })
    }

    pub fn resize(&mut self, new_size: PhysicalSize<u32>) {
        if new_size.width > 0 && new_size.height > 0 {
            self.config.width  = new_size.width;
            self.config.height = new_size.height;
            self.surface.configure(&self.device, &self.config);
        }
    }

    pub fn update(&mut self) {
        let now = Instant::now();
        let dt  = (now - self.last_frame).as_secs_f32();
        self.last_frame = now;

        self.camera.update(&mut self.input, dt);

        let fwd   = self.camera.forward();
        let right = self.camera.right();
        let up    = right.cross(fwd).normalize();

        let uniforms = Uniforms {
            cam_pos:     self.camera.pos.to_array(),
            time:        self.start.elapsed().as_secs_f32(),
            cam_forward: fwd.to_array(),
            width:       self.config.width as f32,
            cam_right:   right.to_array(),
            height:      self.config.height as f32,
            cam_up:      up.to_array(),
            _pad:        0.0,
        };

        self.queue.write_buffer(&self.uniform_buffer, 0, bytemuck::bytes_of(&uniforms));
    }

    pub fn render(&mut self) -> Result<(), wgpu::SurfaceError> {
        let output = self.surface.get_current_texture()?;
        let view   = output.texture.create_view(&wgpu::TextureViewDescriptor::default());

        let mut encoder = self.device.create_command_encoder(
            &wgpu::CommandEncoderDescriptor { label: None }
        );

        {
            let mut pass = encoder.begin_render_pass(&wgpu::RenderPassDescriptor {
                label: None,
                color_attachments: &[Some(wgpu::RenderPassColorAttachment {
                    view: &view,
                    resolve_target: None,
                    ops: wgpu::Operations {
                        load: wgpu::LoadOp::Clear(wgpu::Color::BLACK),
                        store: true,
                    },
                })],
                depth_stencil_attachment: None,
            });

            pass.set_pipeline(&self.pipeline);
            pass.set_bind_group(0, &self.bind_group, &[]);
            pass.draw(0..6, 0..1);
        }

        self.queue.submit(std::iter::once(encoder.finish()));
        output.present();
        Ok(())
    }
}
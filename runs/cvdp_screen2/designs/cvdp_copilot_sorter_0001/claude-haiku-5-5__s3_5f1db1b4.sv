module sorting_engine #(
    parameter N     = 8,                  // number of elements (>= 2)
    parameter WIDTH = 8                   // bits per element (>= 1)
) (
    input  logic               clk,       // clock
    input  logic               rst,       // asynchronous reset, active high
    input  logic               start,     // start request
    input  logic [N*WIDTH-1:0] in_data,   // unsorted array, element i at [i*WIDTH +: WIDTH]
    output logic               done,      // one-cycle pulse when out_data is updated
    output logic [N*WIDTH-1:0] out_data   // sorted array, element i at [i*WIDTH +: WIDTH]
);

    // Total compare steps: (N-1) passes of N slots each (last slot in a pass is idle)
    localparam int STEPS = N*(N-1);
    // Edge number (relative to the start edge) at which done is set
    localparam int K     = STEPS + 1;
    localparam int CW    = $clog2(STEPS + 2);

    logic [CW-1:0]         tick;       // 0 = idle, 1..STEPS = compare steps, K = completion
    logic [N*WIDTH-1:0]    work;       // working array
    logic [N*WIDTH-1:0]    work_nxt;   // next value of working array
    logic [CW-1:0]         pos;        // slot index within a pass

    // Slot index within the current pass
    always_comb begin
        pos = (tick - 1'b1) % N;
    end

    // One compare-and-swap per step, selected by slot index
    always_comb begin
        logic [WIDTH-1:0] a;
        logic [WIDTH-1:0] b;
        work_nxt = work;
        for (int k = 0; k < N-1; k++) begin
            a = work[k*WIDTH +: WIDTH];
            b = work[(k+1)*WIDTH +: WIDTH];
            if ((pos == k) && (a > b)) begin
                work_nxt[k*WIDTH +: WIDTH]     = b;
                work_nxt[(k+1)*WIDTH +: WIDTH] = a;
            end
        end
    end

    // Control: sequencing, done pulse
    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            tick <= '0;
            done <= 1'b0;
        end
        else begin
            done <= 1'b0;
            if (tick == '0) begin
                if (start)
                    tick <= CW'(1);
            end
            else if (tick == CW'(K)) begin
                tick <= '0;
                done <= 1'b1;
            end
            else begin
                tick <= tick + 1'b1;
            end
        end
    end

    // Datapath: capture input, perform swaps, latch output at completion
    always_ff @(posedge clk) begin
        if (tick == '0) begin
            if (start)
                work <= in_data;
        end
        else if (tick <= CW'(STEPS)) begin
            work <= work_nxt;
        end

        if (tick == CW'(K))
            out_data <= work;
    end

endmodule

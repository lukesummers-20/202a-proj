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

    // Total compare-and-swap steps: N passes of N-1 comparators each
    localparam int K = N * (N - 1);

    typedef enum logic [1:0] {
        IDLE = 2'd0,
        RUN  = 2'd1,
        FIN  = 2'd2,
        WAIT = 2'd3
    } state_t;

    state_t                    state;
    logic [N*WIDTH-1:0]        arr;
    logic [N*WIDTH-1:0]        nxt;
    logic [$clog2(N)-1:0]      j;
    logic [$clog2(N*N)-1:0]    cnt;

    // Combinational compare-and-swap of comparator j
    always_comb begin
        nxt = arr;
        for (int k = 0; k < N-1; k++) begin
            if (j == k && arr[k*WIDTH +: WIDTH] > arr[(k+1)*WIDTH +: WIDTH]) begin
                nxt[k*WIDTH +: WIDTH]     = arr[(k+1)*WIDTH +: WIDTH];
                nxt[(k+1)*WIDTH +: WIDTH] = arr[k*WIDTH +: WIDTH];
            end
        end
    end

    always_ff @(posedge clk or posedge rst) begin
        if (rst) begin
            state <= IDLE;
            done  <= 1'b0;
            cnt   <= '0;
            j     <= '0;
        end
        else begin
            case (state)
                IDLE: begin
                    done <= 1'b0;
                    if (start) begin
                        arr   <= in_data;
                        cnt   <= '0;
                        j     <= '0;
                        state <= RUN;
                    end
                end

                RUN: begin
                    arr <= nxt;
                    j   <= (j == N-2) ? '0 : j + 1'b1;
                    cnt <= cnt + 1'b1;
                    if (cnt == K-1)
                        state <= FIN;
                end

                FIN: begin
                    out_data <= arr;
                    done     <= 1'b1;
                    state    <= WAIT;
                end

                WAIT: begin
                    done <= 1'b0;
                    if (start) begin
                        arr   <= in_data;
                        cnt   <= '0;
                        j     <= '0;
                        state <= RUN;
                    end
                    else begin
                        state <= IDLE;
                    end
                end

                default: state <= IDLE;
            endcase
        end
    end

endmodule

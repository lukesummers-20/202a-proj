module i2c_filter (
    input  logic clk,
    input  logic rst,
    input  logic d,
    output logic q
);
    logic       s1, s2;
    logic [2:0] c;

    always_ff @(posedge clk) begin
        if (rst) begin
            s1 <= 1'b1;
            s2 <= 1'b1;
            q  <= 1'b1;
            c  <= 3'd0;
        end else begin
            s1 <= d;
            s2 <= s1;
            if (s2 != q) begin
                if (c == 3'd4) begin
                    q <= s2;
                    c <= 3'd0;
                end else begin
                    c <= c + 3'd1;
                end
            end else begin
                c <= 3'd0;
            end
        end
    end
endmodule

module i2c_slave (
    input  logic       clk,     // system clock
    input  logic       rst,     // active-high synchronous reset
    input  logic       scl,     // I2C clock line (driven by the master)
    input  logic       sda_i,   // I2C data line as seen on the bus
    output logic       sda_o,   // 0 = this device pulls the data line low, 1 = released
    output logic [7:0] reg0_o,  // register 0 (read/write over I2C)
    output logic [7:0] reg1_o,  // register 1 (read/write over I2C)
    output logic [7:0] reg2_o,  // register 2 (read/write over I2C)
    output logic [7:0] reg3_o,  // register 3 (read/write over I2C)
    input  logic [7:0] reg4_i,  // register 4 (read-only over I2C)
    input  logic [7:0] reg5_i,  // register 5 (read-only over I2C)
    input  logic [7:0] reg6_i,  // register 6 (read-only over I2C)
    input  logic [7:0] reg7_i   // register 7 (read-only over I2C)
);

    typedef enum logic [2:0] {
        ST_IDLE,
        ST_RX,
        ST_ACKW,
        ST_ACK,
        ST_TX,
        ST_MACK,
        ST_MACKOK
    } state_t;

    typedef enum logic [1:0] {
        K_ADDR,
        K_PTR,
        K_DATA
    } kind_t;

    state_t state;
    kind_t  kind;
    logic   rw;          // 1 = read transfer
    logic [2:0] cnt;
    logic [7:0] shreg;
    logic [7:0] ptr;
    logic [7:0] r0, r1, r2, r3;

    logic scl_f, sda_f;
    logic scl_p, sda_p;

    i2c_filter u_fscl (.clk(clk), .rst(rst), .d(scl),   .q(scl_f));
    i2c_filter u_fsda (.clk(clk), .rst(rst), .d(sda_i), .q(sda_f));

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_p <= 1'b1;
            sda_p <= 1'b1;
        end else begin
            scl_p <= scl_f;
            sda_p <= sda_f;
        end
    end

    logic scl_rise, scl_fall, start_c, stop_c;
    assign scl_rise = scl_f & ~scl_p;
    assign scl_fall = ~scl_f & scl_p;
    assign start_c  = scl_f & sda_p & ~sda_f;
    assign stop_c   = scl_f & ~sda_p & sda_f;

    logic [7:0] rd_data;
    always_comb begin
        case (ptr)
            8'd0:    rd_data = r0;
            8'd1:    rd_data = r1;
            8'd2:    rd_data = r2;
            8'd3:    rd_data = r3;
            8'd4:    rd_data = reg4_i;
            8'd5:    rd_data = reg5_i;
            8'd6:    rd_data = reg6_i;
            8'd7:    rd_data = reg7_i;
            default: rd_data = 8'h00;
        endcase
    end

    assign reg0_o = r0;
    assign reg1_o = r1;
    assign reg2_o = r2;
    assign reg3_o = r3;

    logic [7:0] byte_n;
    assign byte_n = {shreg[6:0], sda_f};

    always_ff @(posedge clk) begin
        if (rst) begin
            state <= ST_IDLE;
            kind  <= K_ADDR;
            rw    <= 1'b0;
            cnt   <= 3'd0;
            shreg <= 8'h00;
            ptr   <= 8'h00;
            r0    <= 8'h00;
            r1    <= 8'h00;
            r2    <= 8'h00;
            r3    <= 8'h00;
            sda_o <= 1'b1;
        end else if (start_c) begin
            state <= ST_RX;
            kind  <= K_ADDR;
            cnt   <= 3'd0;
            sda_o <= 1'b1;
        end else if (stop_c) begin
            state <= ST_IDLE;
            sda_o <= 1'b1;
        end else begin
            case (state)
                ST_IDLE: begin
                    sda_o <= 1'b1;
                end

                ST_RX: begin
                    if (scl_rise) begin
                        shreg <= byte_n;
                        if (cnt == 3'd7) begin
                            cnt <= 3'd0;
                            case (kind)
                                K_ADDR: begin
                                    if (byte_n[7:1] == 7'h3C) begin
                                        rw    <= byte_n[0];
                                        kind  <= K_PTR;
                                        state <= ST_ACKW;
                                    end else begin
                                        state <= ST_IDLE;
                                    end
                                end
                                K_PTR: begin
                                    ptr   <= byte_n;
                                    kind  <= K_DATA;
                                    state <= ST_ACKW;
                                end
                                default: begin
                                    case (ptr)
                                        8'd0: r0 <= byte_n;
                                        8'd1: r1 <= byte_n;
                                        8'd2: r2 <= byte_n;
                                        8'd3: r3 <= byte_n;
                                        default: ;
                                    endcase
                                    ptr   <= ptr + 8'd1;
                                    state <= ST_ACKW;
                                end
                            endcase
                        end else begin
                            cnt <= cnt + 3'd1;
                        end
                    end
                end

                ST_ACKW: begin
                    if (scl_fall) begin
                        sda_o <= 1'b0;
                        state <= ST_ACK;
                    end
                end

                ST_ACK: begin
                    if (scl_fall) begin
                        if (rw) begin
                            shreg <= rd_data;
                            sda_o <= rd_data[7];
                            cnt   <= 3'd0;
                            state <= ST_TX;
                        end else begin
                            sda_o <= 1'b1;
                            cnt   <= 3'd0;
                            state <= ST_RX;
                        end
                    end
                end

                ST_TX: begin
                    if (scl_fall) begin
                        if (cnt == 3'd7) begin
                            sda_o <= 1'b1;
                            ptr   <= ptr + 8'd1;
                            state <= ST_MACK;
                        end else begin
                            sda_o <= shreg[6];
                            shreg <= {shreg[6:0], 1'b0};
                            cnt   <= cnt + 3'd1;
                        end
                    end
                end

                ST_MACK: begin
                    if (scl_rise) begin
                        if (!sda_f) state <= ST_MACKOK;
                        else        state <= ST_IDLE;
                    end
                end

                ST_MACKOK: begin
                    if (scl_fall) begin
                        shreg <= rd_data;
                        sda_o <= rd_data[7];
                        cnt   <= 3'd0;
                        state <= ST_TX;
                    end
                end

                default: begin
                    state <= ST_IDLE;
                    sda_o <= 1'b1;
                end
            endcase
        end
    end

endmodule

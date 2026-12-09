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
        ST_IGN,
        ST_ADDR,
        ST_PTR,
        ST_WDATA,
        ST_RD_DATA,
        ST_RD_MACK
    } state_t;

    state_t state;

    // synchronizers and glitch filters
    logic scl_s1, scl_s2, scl_f, scl_d;
    logic sda_s1, sda_s2, sda_f, sda_d;
    logic [2:0] scl_c, sda_c;

    logic scl_rise, scl_fall, start_c, stop_c;

    assign scl_rise = scl_f & ~scl_d;
    assign scl_fall = ~scl_f & scl_d;
    assign start_c  = scl_f & sda_d & ~sda_f;
    assign stop_c   = scl_f & ~sda_d & sda_f;

    logic [7:0] ptr;
    logic [7:0] sh;
    logic [7:0] tx;
    logic [3:0] cnt;
    logic [2:0] bcnt;
    logic       is_read;
    logic       mack;

    logic [7:0] rdval;
    always_comb begin
        case (ptr)
            8'd0:    rdval = reg0_o;
            8'd1:    rdval = reg1_o;
            8'd2:    rdval = reg2_o;
            8'd3:    rdval = reg3_o;
            8'd4:    rdval = reg4_i;
            8'd5:    rdval = reg5_i;
            8'd6:    rdval = reg6_i;
            8'd7:    rdval = reg7_i;
            default: rdval = 8'h00;
        endcase
    end

    always_ff @(posedge clk) begin
        if (rst) begin
            scl_s1 <= 1'b1; scl_s2 <= 1'b1; scl_f <= 1'b1; scl_d <= 1'b1;
            sda_s1 <= 1'b1; sda_s2 <= 1'b1; sda_f <= 1'b1; sda_d <= 1'b1;
            scl_c  <= 3'd0; sda_c  <= 3'd0;
            state  <= ST_IGN;
            sda_o  <= 1'b1;
            cnt    <= 4'd0;
            bcnt   <= 3'd0;
            is_read <= 1'b0;
            mack   <= 1'b1;
        end else begin
            // synchronizers
            scl_s1 <= scl;
            scl_s2 <= scl_s1;
            sda_s1 <= sda_i;
            sda_s2 <= sda_s1;
            scl_d  <= scl_f;
            sda_d  <= sda_f;

            // glitch filters: change only after 5 consecutive differing samples
            if (scl_s2 != scl_f) begin
                if (scl_c == 3'd4) begin
                    scl_f <= scl_s2;
                    scl_c <= 3'd0;
                end else begin
                    scl_c <= scl_c + 3'd1;
                end
            end else begin
                scl_c <= 3'd0;
            end

            if (sda_s2 != sda_f) begin
                if (sda_c == 3'd4) begin
                    sda_f <= sda_s2;
                    sda_c <= 3'd0;
                end else begin
                    sda_c <= sda_c + 3'd1;
                end
            end else begin
                sda_c <= 3'd0;
            end

            // protocol
            if (start_c) begin
                state <= ST_ADDR;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (stop_c) begin
                state <= ST_IGN;
                cnt   <= 4'd0;
                sda_o <= 1'b1;
            end else if (scl_rise) begin
                case (state)
                    ST_ADDR, ST_PTR, ST_WDATA: begin
                        if (cnt < 4'd8) begin
                            sh  <= {sh[6:0], sda_f};
                            cnt <= cnt + 4'd1;
                        end else if (cnt == 4'd8) begin
                            cnt <= 4'd9;
                        end
                    end
                    ST_RD_MACK: begin
                        mack <= sda_f;
                    end
                    default: ;
                endcase
            end else if (scl_fall) begin
                case (state)
                    ST_ADDR: begin
                        if (cnt == 4'd8) begin
                            if (sh[7:1] == 7'h1E) begin
                                sda_o   <= 1'b0;
                                is_read <= sh[0];
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_IGN;
                            end
                        end else if (cnt == 4'd9) begin
                            cnt <= 4'd0;
                            if (is_read) begin
                                sda_o <= rdval[7];
                                tx    <= rdval;
                                bcnt  <= 3'd0;
                                ptr   <= ptr + 8'd1;
                                state <= ST_RD_DATA;
                            end else begin
                                sda_o <= 1'b1;
                                state <= ST_PTR;
                            end
                        end
                    end
                    ST_PTR: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            ptr   <= sh;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                            state <= ST_WDATA;
                        end
                    end
                    ST_WDATA: begin
                        if (cnt == 4'd8) begin
                            sda_o <= 1'b0;
                            case (ptr)
                                8'd0: reg0_o <= sh;
                                8'd1: reg1_o <= sh;
                                8'd2: reg2_o <= sh;
                                8'd3: reg3_o <= sh;
                                default: ;
                            endcase
                            ptr <= ptr + 8'd1;
                        end else if (cnt == 4'd9) begin
                            cnt   <= 4'd0;
                            sda_o <= 1'b1;
                        end
                    end
                    ST_RD_DATA: begin
                        if (bcnt == 3'd7) begin
                            sda_o <= 1'b1;
                            state <= ST_RD_MACK;
                        end else begin
                            bcnt  <= bcnt + 3'd1;
                            tx    <= {tx[6:0], 1'b0};
                            sda_o <= tx[6];
                        end
                    end
                    ST_RD_MACK: begin
                        if (!mack) begin
                            sda_o <= rdval[7];
                            tx    <= rdval;
                            bcnt  <= 3'd0;
                            ptr   <= ptr + 8'd1;
                            state <= ST_RD_DATA;
                        end else begin
                            sda_o <= 1'b1;
                            state <= ST_IGN;
                        end
                    end
                    default: ;
                endcase
            end
        end
    end

endmodule
